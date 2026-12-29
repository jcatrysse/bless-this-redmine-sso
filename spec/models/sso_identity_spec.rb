# frozen_string_literal: true

require_relative '../rails_helper'
require 'rake'
require 'securerandom'

RSpec.describe 'SsoIdentity' do
  let(:issuer) { 'https://id.example.com' }
  let(:users) { Array.new(2) { create_user } }

  after { users.each { |user| User.find_by(id: user.id)&.destroy } }

  def create_user
    user = User.new(firstname: 'First', lastname: 'Last', language: 'en')
    user.login = "sso_#{SecureRandom.hex(4)}"
    user.mail = "#{user.login}@example.net"
    user.password = user.password_confirmation = 'Passw0rd!Passw0rd'
    user.save!
    user
  end

  def link(user, subject, issuer: self.issuer)
    SsoIdentity.create!(user: user, issuer: issuer, subject: subject)
  end

  def linked
    SsoIdentity.where(user_id: users.map(&:id)).pluck(:user_id)
  end

  it 'belongs to one user' do
    link(users[0], 's-1')
    expect { link(users[1], 's-1') }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  # An account belongs to one provider (Jan, 2026-12-29); before that a user
  # could have one at every issuer.
  it 'is the only one of a user, also at another issuer' do
    link(users[0], 's-1')
    expect { link(users[0], 's-2') }.to raise_error(ActiveRecord::RecordNotUnique)
    expect { link(users[0], 's-1', issuer: 'https://other.example.com') }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'tells subjects apart by case and accent' do
    link(users[0], 'cafe')
    link(users[1], 'CAFE')
    expect(SsoIdentity.user_for(issuer: issuer, subject: 'cafe')).to eq(users[0])
    expect(SsoIdentity.user_for(issuer: issuer, subject: 'CAFE')).to eq(users[1])
    expect(SsoIdentity.user_for(issuer: issuer, subject: 'café')).to be_nil
  end

  it 'goes when the user is deleted' do
    link(users[0], 's-1')
    link(users[1], 's-2')
    users[0].destroy
    expect(linked).to eq([users[1].id])
  end

  it 'is removed by the unlink task, for that user only' do
    Rails.application.load_tasks unless Rake::Task.task_defined?('redmine:bless_this_sso:unlink')
    task = Rake::Task['redmine:bless_this_sso:unlink']
    link(users[0], 's-1')
    link(users[1], 's-2')
    login = ENV['LOGIN']
    begin
      ENV['LOGIN'] = users[0].login
      expect { task.execute }.to output(/1 link/).to_stdout
      expect(linked).to eq([users[1].id])

      ENV['LOGIN'] = 'nobody'
      expect { expect { task.execute }.to raise_error(SystemExit) }.to output(/no user with the login 'nobody'/).to_stderr
    ensure
      ENV['LOGIN'] = login
    end
  end

  # What rake redmine:plugins:migrate NAME=... VERSION=0 does, and back.
  it 'leaves with the migration and comes back' do
    plugin = Redmine::Plugin.find(:bless_this_redmine_sso)
    connection = ActiveRecord::Base.connection
    begin
      ActiveRecord::Migration.suppress_messages { plugin.migrate(0) }
      expect(connection.table_exists?(:sso_identities)).to be(false)
      expect(connection.table_exists?(:sso_providers)).to be(false)
    ensure
      ActiveRecord::Migration.suppress_messages { plugin.migrate }
    end
    unique = connection.indexes(:sso_identities).select(&:unique).map(&:columns)
    expect(unique).to contain_exactly(%w[issuer subject], %w[user_id])
    link(users[0], 's-1')
  end
end
