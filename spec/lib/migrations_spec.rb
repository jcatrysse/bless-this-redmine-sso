# frozen_string_literal: true

require_relative '../rails_helper'
require_relative '../../db/migrate/004_limit_sso_identities_to_one_per_user'
require 'securerandom'

# From one provider in the settings to a table with providers. The migrations
# run on what an installation really has in its settings row.
RSpec.describe 'The migrations to several providers' do
  let(:name) { 'plugin_bless_this_redmine_sso' }
  let(:move) { MoveSettingsToFirstProvider.new }
  let(:limit) { LimitSsoIdentitiesToOnePerUser.new }
  let(:old_settings) do
    {
      'oauth_enabled' => '1', 'oauth_sso_only' => '1', 'oauth_bypass_twofa' => '1', 'oauth_sudo_max_age' => '7',
      'oauth_provider_name' => 'Example ID', 'oauth_client_id' => 'cid', 'oauth_client_secret' => 'the-secret',
      'oauth_authorize_url' => 'https://id.example.com/authorize', 'oauth_token_url' => 'https://id.example.com/token',
      'oauth_userinfo_url' => 'https://id.example.com/userinfo', 'oauth_scope' => 'openid', 'oauth_expected_issuer' => 'https://id.example.com',
      'oauth_expected_client_id' => '', 'oauth_jwks_url' => 'https://id.example.com/jwks', 'oauth_pkce' => '1', 'oauth_redirect_uri' => '',
      'oauth_logout_url' => 'https://id.example.com/logout', 'oauth_mapping_preset' => 'microsoft', 'oauth_login_field' => 'userPrincipalName',
      'oauth_case_insensitive_login' => '0', 'oauth_email_field' => 'mail', 'oauth_firstname_field' => 'givenName', 'oauth_lastname_field' => 'surname',
      'oauth_custom_field_7' => 'department', 'oauth_custom_field_8' => '', 'oauth_auto_create' => '1', 'oauth_match_by_email' => '1',
      'oauth_auth_source_id' => '3', 'oauth_default_groups' => '1,2'
    }
  end

  before { SsoProvider.delete_all }

  after do
    Setting.where(name: name).delete_all
    Setting.clear_cache
    SsoProvider.delete_all
  end

  # nil for an installation where the settings were never saved.
  def store(yaml)
    Setting.where(name: name).delete_all
    MoveSettingsToFirstProvider::StoredSetting.create!(name: name, value: yaml, updated_on: Time.current) unless yaml.nil?
    Setting.clear_cache
  end

  def run(migration, direction)
    ActiveRecord::Migration.suppress_messages { migration.public_send(direction) }
    Setting.clear_cache
    SsoProvider.reset_column_information
  end

  def stored
    YAML.safe_load(Setting.where(name: name).pick(:value), permitted_classes: [ActiveSupport::HashWithIndifferentAccess])
  end

  it 'makes the first provider of the settings and leaves what is the same for all of them' do
    store(old_settings.to_yaml)
    run(move, :up)
    expect(SsoProvider.count).to eq(1)
    expect(SsoProvider.first).to have_attributes(
      name: 'Example ID', active: true, client_id: 'cid', client_secret: 'the-secret', authorize_url: 'https://id.example.com/authorize',
      token_url: 'https://id.example.com/token', userinfo_url: 'https://id.example.com/userinfo', scope: 'openid',
      expected_issuer: 'https://id.example.com', expected_client_id: '', jwks_url: 'https://id.example.com/jwks', pkce: true,
      redirect_uri: '', logout_url: 'https://id.example.com/logout', bypass_twofa: true, mapping_preset: 'microsoft',
      login_field: 'userPrincipalName', case_insensitive_login: false, email_field: 'mail', firstname_field: 'givenName',
      lastname_field: 'surname', custom_fields: { '7' => 'department' }, auto_create: true, update_existing: false, match_by_email: true,
      accounts: '3', default_groups: '1,2'
    )
    expect(SsoProvider.first).to be_valid
    expect(stored).to eq('oauth_enabled' => '1', 'oauth_sso_only' => '1', 'oauth_sudo_max_age' => '7')
    expect(BlessThisRedmineSso::Connection.sso_only?).to be(true)
  end

  it 'reads the settings in every form that Redmine stored them in' do
    [old_settings.with_indifferent_access.to_yaml, old_settings.to_yaml].each do |yaml|
      SsoProvider.delete_all
      store(yaml)
      run(move, :up)
      expect(SsoProvider.pluck(:client_id)).to eq(['cid'])
    end
  end

  it 'leaves the emergency SQL working on what it stores' do
    store(old_settings.to_yaml)
    run(move, :up)
    ActiveRecord::Base.connection.execute(I18n.t('bless_this_redmine_sso.warning_sso_only_db_command', locale: :en))
    Setting.clear_cache
    expect(stored).to eq('oauth_enabled' => '1', 'oauth_sso_only' => '0', 'oauth_sudo_max_age' => '7')
  end

  it 'takes any account where no authentication mode was chosen' do
    store(old_settings.merge('oauth_auth_source_id' => '').to_yaml)
    run(move, :up)
    expect(SsoProvider.first.accounts).to eq('any')
  end

  it 'makes no provider where nothing was filled in' do
    [nil, '', {}.to_yaml, { 'oauth_enabled' => '0', 'oauth_provider_name' => 'OAuth Provider', 'oauth_scope' => 'openid' }.to_yaml].each do |yaml|
      store(yaml)
      run(move, :up)
      expect(SsoProvider.count).to eq(0), "a provider for #{yaml.inspect}"
    end
    expect(stored).to eq('oauth_enabled' => '0')
  end

  it 'goes back to the settings as they were' do
    store(old_settings.to_yaml)
    run(move, :up)
    run(move, :down)
    expect(SsoProvider.count).to eq(0)
    expect(stored).to eq(old_settings.except('oauth_custom_field_8').merge('oauth_update_existing' => '0'))
  end

  describe 'one identity per user' do
    let(:users) do
      Array.new(3) do
        user = User.new(firstname: 'First', lastname: 'Last', language: 'en')
        user.login = "sso_#{SecureRandom.hex(4)}"
        user.mail = "#{user.login}@example.net"
        user.password = user.password_confirmation = 'Passw0rd!Passw0rd'
        user.save!
        user
      end
    end

    after { users.each(&:destroy) }

    it 'keeps the identity at the provider, and everybody else\'s' do
      store(old_settings.to_yaml)
      run(move, :up)
      run(limit, :down)
      begin
        { 0 => %w[old id new], 1 => %w[old new], 2 => %w[old] }.each do |index, hosts|
          hosts.each { |host| SsoIdentity.create!(user: users[index], issuer: "https://#{host}.example.com", subject: "s-#{index}") }
        end
      ensure
        run(limit, :up)
      end
      expect(users.map { |user| SsoIdentity.where(user_id: user.id).pluck(:issuer) })
        .to eq([['https://id.example.com'], ['https://new.example.com'], ['https://old.example.com']])
      expect(SsoIdentity.user_for(issuer: 'https://id.example.com', subject: 's-0')).to eq(users[0])
    end
  end
end
