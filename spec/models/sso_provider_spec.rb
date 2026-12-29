# frozen_string_literal: true

require_relative '../rails_helper'
require 'securerandom'

RSpec.describe 'SsoProvider' do
  let(:mode) { AuthSource.create!(name: "Mode #{SecureRandom.hex(4)}") }
  let(:first) do
    configure_sso('oauth_enabled' => '1', 'oauth_provider_name' => 'First', 'oauth_expected_issuer' => 'https://first.example.com')
  end

  after { mode.destroy }

  def second(attributes = {})
    SsoProvider.new({ name: 'Second', accounts: 'own', expected_issuer: 'https://second.example.com' }.merge(attributes))
  end

  def errors(provider)
    provider.valid?
    provider.errors.full_messages
  end

  def message(key, **)
    I18n.t(key, scope: :bless_this_redmine_sso, **)
  end

  it 'has a name of its own' do
    first.update!(accounts: 'internal')
    expect(errors(second(name: ' '))).to eq(["Name cannot be blank"])
    expect(errors(second(name: 'FIRST'))).to eq(['Name has already been taken'])
    expect(errors(second)).to be_empty
  end

  it 'has an issuer of its own, in any spelling that means the same tenant' do
    first.update!(accounts: 'internal')
    expect(errors(second(expected_issuer: 'https://first.example.com'))).to eq([message(:error_issuer_taken, name: 'First')])

    tenant = SecureRandom.uuid
    first.update!(expected_issuer: "https://login.microsoftonline.com/#{tenant}/v2.0")
    ["https://login.microsoftonline.com/#{tenant.upcase}/v2.0", "https://sts.windows.net/#{tenant}/"].each do |issuer|
      expect(errors(second(expected_issuer: issuer))).to eq([message(:error_issuer_taken, name: 'First')])
    end
    expect(errors(second(expected_issuer: "https://login.microsoftonline.com/#{SecureRandom.uuid}/v2.0"))).to be_empty
    # Not filled in yet is no issuer, so two providers can both wait for it.
    first.update!(expected_issuer: '')
    expect(errors(second(expected_issuer: ''))).to be_empty
  end

  it 'shares its accounts with no other provider, active or not' do
    first.update!(active: false)
    expect(first.accounts).to eq('any')
    expect(errors(second)).to eq([message(:error_accounts_any_other, name: 'First')])

    first.update!(accounts: 'internal')
    expect(errors(second(accounts: 'any'))).to eq([message(:error_accounts_any)])
    expect(errors(second(accounts: 'internal'))).to eq([message(:error_accounts_taken, name: 'First')])
    expect(errors(second(accounts: mode.id.to_s))).to be_empty

    first.update!(accounts: mode.id.to_s)
    expect(errors(second(accounts: mode.id.to_s))).to eq([message(:error_accounts_taken, name: 'First')])
    expect(errors(second(accounts: "0#{mode.id}"))).to eq([message(:error_accounts_taken, name: 'First')])
    first.update!(accounts: 'own')
    expect(errors(second(accounts: 'own'))).to be_empty
    ['', 'x', '1x'].each { |value| expect(errors(second(accounts: value))).to eq([message(:error_accounts_invalid)]) }
  end

  it 'takes only the accounts that are its own' do
    internal = User.new
    with_mode = User.new(auth_source_id: mode.id)
    taken = ->(accounts) { first.accounts = accounts; [internal, with_mode].map { |user| first.takes?(user) } }
    expect(%w[any internal own].map(&taken) << taken.call(mode.id.to_s)).to eq([[true, true], [true, false], [false, false], [false, true]])
    # Whatever is stored: with a second provider, any account is none.
    second.save!(validate: false)
    expect(taken.call('any')).to eq([false, false])
  end

  it 'keeps its secret as core keeps the password of an LDAP connection' do
    Redmine::Configuration.with('database_cipher_key' => 'key') do
      first.update!(client_secret: 'secret')
      expect(SsoProvider.where(id: first.id).pick(:client_secret)).to start_with('aes-256-cbc:')
      expect(SsoProvider.find(first.id).client_secret).to eq('secret')
    end
  end

  it 'never gets the secret of another provider from configuration.yml' do
    first.update!(client_secret: 'stored')
    [[1, 'bless_this_sso_client_secret'], [2, 'bless_this_sso_client_secret_2']].each do |id, key|
      allow(first).to receive(:id).and_return(id)
      expect(BlessThisRedmineSso::Connection.client_secret_key(first)).to eq(key)
    end
    Redmine::Configuration.with('bless_this_sso_client_secret' => 'of-the-first') do
      expect(BlessThisRedmineSso::Connection.client_secret(first)).to eq('stored')
      expect(BlessThisRedmineSso::Connection.client_secret(second)).to eq('')
    end
  end

  it 'cannot be the last one to go in SSO-only mode' do
    first.update!(accounts: 'internal')
    other = second.tap(&:save!)
    Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '1', 'oauth_sso_only' => '1' }
    expect(first.update(active: false)).to be(true)
    expect(other.update(active: false)).to be(false)
    other = SsoProvider.find(other.id)
    expect(other.destroy).to be(false)
    expect(other.errors.full_messages).to eq([message(:error_last_provider)])
    expect(first.destroy).to be_truthy
    Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '1', 'oauth_sso_only' => '0' }
    expect(other.destroy).to be_truthy
  end

  it 'waits for another one that is saved at the same time' do
    first.update!(accounts: 'internal')
    other = second.tap(&:save!)
    Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '1', 'oauth_sso_only' => '1' }
    { update: ->(provider) { provider.update(active: false) }, destroy: ->(provider) { provider.destroy } }.each_value do |action|
      result = nil
      meanwhile = nil
      SsoProvider.transaction do
        SsoProvider.find(first.id).update!(active: false)
        meanwhile = Thread.new { SsoProvider.connection_pool.with_connection { result = action.call(SsoProvider.find(other.id)) } }
        meanwhile.join(1)
      end
      meanwhile.join
      expect(result).to be(false)
      expect(SsoProvider.available.ids).to eq([other.id])
      SsoProvider.find(first.id).update!(active: true)
    end
  end
end
