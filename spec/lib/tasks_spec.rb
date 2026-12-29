# frozen_string_literal: true

require_relative '../rails_helper'
require 'rake'
require 'securerandom'

RSpec::Matchers.define_negated_matcher :not_include, :include

RSpec.describe 'The rake tasks' do
  let(:connection) do
    { 'OAUTH_PROVIDER_NAME' => 'First', 'OAUTH_CLIENT_ID' => 'cid', 'OAUTH_CLIENT_SECRET' => 'secret',
      'OAUTH_AUTHORIZE_URL' => 'https://first.example.com/authorize', 'OAUTH_TOKEN_URL' => 'https://first.example.com/token',
      'OAUTH_USERINFO_URL' => 'https://first.example.com/userinfo', 'OAUTH_EXPECTED_ISSUER' => 'https://first.example.com' }
  end
  let(:second_connection) do
    connection.except('OAUTH_PROVIDER_NAME').transform_values { |value| value.sub('first', 'second') }
              .merge('PROVIDER' => 'Second', 'OAUTH_CLIENT_ID' => 'cid-2')
  end

  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?('redmine:bless_this_sso:configure')
    SsoProvider.delete_all
    Setting.plugin_bless_this_redmine_sso = {}
  end

  after do
    SsoProvider.delete_all
    Setting.plugin_bless_this_redmine_sso = {}
  end

  def run(task, env = {})
    before = ENV.to_h
    output = StringIO.new
    streams = [$stdout, $stderr]
    $stdout = $stderr = output
    ENV.update(env)
    Rake::Task["redmine:bless_this_sso:#{task}"].execute
    output.string
  rescue SystemExit => e
    "#{output.string}exit #{e.status}"
  ensure
    $stdout, $stderr = streams
    ENV.replace(before)
  end

  def globals
    Setting.clear_cache
    Setting.plugin_bless_this_redmine_sso.to_h
  end

  def two_providers
    run(:configure, connection.merge('OAUTH_AUTH_SOURCE_ID' => 'internal'))
    run(:configure, second_connection)
    SsoProvider.sorted.to_a
  end

  describe 'without PROVIDER' do
    it 'configures the first provider and turns SSO on, as before' do
      expect(run(:configure, connection)).to include('configured successfully')
      expect(SsoProvider.sole).to have_attributes(
        name: 'First', client_id: 'cid', client_secret: 'secret', expected_issuer: 'https://first.example.com', active: true,
        accounts: 'any', pkce: true, bypass_twofa: true, auto_create: false, update_existing: true, match_by_email: false,
        case_insensitive_login: true, login_field: 'preferred_username,sub,login,userPrincipalName'
      )
      expect(globals).to eq('oauth_enabled' => '1', 'oauth_sso_only' => '0', 'oauth_sudo_max_age' => '5')

      run(:configure, connection.merge('OAUTH_CLIENT_ID' => 'new', 'OAUTH_SUDO_MAX_AGE' => '9'))
      expect(SsoProvider.sole.client_id).to eq('new')
      expect(globals['oauth_sudo_max_age']).to eq('9')
    end

    it 'is about the first provider when there are more' do
      first, second = two_providers
      run(:disable_pkce)
      run(:enable_match_by_email)
      expect([first, second].map { |provider| provider.reload.slice(:pkce, :match_by_email).values }).to eq([[false, true], [true, false]])
      run(:configure, connection.merge('OAUTH_CLIENT_ID' => 'new'))
      expect(SsoProvider.sorted.pluck(:client_id, :accounts)).to eq([%w[new internal], %w[cid-2 own]])
    end

    it 'turns all of SSO off and on, and leaves the providers as they are' do
      two_providers
      run(:disable)
      expect(BlessThisRedmineSso::Connection.enabled?).to be(false)
      expect(SsoProvider.sorted.pluck(:active)).to eq([true, true])
      run(:enable)
      expect(BlessThisRedmineSso::Connection.enabled?).to be(true)
    end
  end

  describe 'with PROVIDER' do
    it 'adds a provider under a new name, and leaves the rest alone' do
      run(:configure, connection.merge('OAUTH_AUTH_SOURCE_ID' => 'internal'))
      run(:enable_sso_only)
      before = globals
      expect(run(:configure, second_connection)).to include('configured successfully')
      expect(SsoProvider.sorted.pluck(:name, :client_id, :accounts, :active))
        .to eq([['First', 'cid', 'internal', true], ['Second', 'cid-2', 'own', true]])
      expect(globals).to eq(before)
      expect(before).to include('oauth_sso_only' => '1')
    end

    it 'finds one by its ID or its name' do
      first, second = two_providers
      run(:disable, 'PROVIDER' => second.id.to_s)
      expect(second.reload.active).to be(false)
      run(:enable, 'PROVIDER' => 'second')
      expect(second.reload.active).to be(true)
      run(:disable_bypass_twofa, 'PROVIDER' => 'Second')
      expect([first, second].map { |provider| provider.reload.bypass_twofa }).to eq([true, false])
      expect(BlessThisRedmineSso::Connection.enabled?).to be(true)
      expect(run(:status, 'PROVIDER' => 'Second')).to include("Provider #{second.id}: Second").and not_include(': First')
    end

    it 'stops at one that does not exist' do
      two_providers
      [:enable, :disable, :reset, :test, :status, :unlink, :disable_pkce].each do |task|
        expect(run(task, 'PROVIDER' => 'Third', 'LOGIN' => 'admin')).to include("no provider 'Third'").and include('exit 1')
      end
      expect(run(:configure, connection.merge('PROVIDER' => '99999'))).to include("no provider '99999'").and include('exit 1')
      expect(SsoProvider.count).to eq(2)
    end

    it 'saves nothing that is not valid' do
      run(:configure, connection)
      expect(run(:configure, second_connection)).to include('First takes any account').and include('exit 1')
      expect(SsoProvider.pluck(:name)).to eq(['First'])
    end

    it 'resets only that one' do
      first, second = two_providers
      run(:reset, 'PROVIDER' => 'Second')
      expect(second.reload).to have_attributes(name: 'Second', accounts: 'own', active: false, client_id: nil, client_secret: be_blank)
      expect(first.reload).to have_attributes(active: true, client_id: 'cid')
      expect(BlessThisRedmineSso::Connection.enabled?).to be(true)
    end

    it 'removes the link of a user only at that one' do
      _first, second = two_providers
      user = User.new(firstname: 'First', lastname: 'Last', language: 'en')
      user.login = "sso_#{SecureRandom.hex(4)}"
      user.mail = "#{user.login}@example.net"
      user.password = user.password_confirmation = 'Passw0rd!Passw0rd'
      user.save!
      SsoIdentity.link(user, issuer: second.identity_issuer, subject: 's-1')
      run(:unlink, 'LOGIN' => user.login, 'PROVIDER' => 'First')
      expect(user.sso_identities.count).to eq(1)
      run(:unlink, 'LOGIN' => user.login, 'PROVIDER' => 'Second')
      expect(user.sso_identities.count).to eq(0)
    ensure
      user&.destroy
    end
  end

  it 'reset without PROVIDER turns SSO off and empties the first provider' do
    first, second = two_providers
    run(:reset)
    expect(globals).to eq({})
    expect([first, second].map { |provider| provider.reload.client_id }).to eq([nil, 'cid-2'])
  end

  it 'never shows the secret' do
    output = run(:configure, connection.merge('OAUTH_CLIENT_SECRET' => 'very-secret')) + run(:status) + run(:test)
    expect(output).to include('Configuration test complete')
    expect(output).not_to include('very-secret')
  end

  it 'needs an active provider for SSO-only mode' do
    expect(run(:enable_sso_only)).to include('must be configured first').and include('exit 1')
    run(:configure, connection)
    run(:disable, 'PROVIDER' => 'First')
    expect(run(:enable_sso_only)).to include('exit 1')
    run(:enable)
    expect(run(:enable_sso_only)).to include('SSO-only mode enabled')
    expect(run(:disable, 'PROVIDER' => 'First')).to include('last active provider').and include('exit 1')
  end
end
