# frozen_string_literal: true

require_relative '../rails_helper'
require 'jwt'
require 'openssl'
require 'securerandom'

# The callback from start to finish: a signed id_token, the user info and the
# plugin settings go in, a session or a refusal comes out. Only the HTTP calls
# to the provider are replaced.
RSpec.describe OauthController, type: :controller do
  let(:rsa_key) { OpenSSL::PKey::RSA.generate(2048) }
  let(:jwk) { JWT::JWK::RSA.new(rsa_key) }
  let(:issuer) { 'https://id.example.com' }
  let(:settings) do
    {
      'oauth_enabled' => '1',
      'oauth_client_id' => 'cid',
      'oauth_client_secret' => 'client-secret-of-32-characters-xx',
      'oauth_authorize_url' => 'https://id.example.com/authorize',
      'oauth_token_url' => 'https://id.example.com/token',
      'oauth_userinfo_url' => 'https://id.example.com/userinfo',
      'oauth_jwks_url' => 'https://id.example.com/jwks',
      'oauth_expected_issuer' => issuer,
      'oauth_login_field' => 'preferred_username',
      'oauth_email_field' => 'email',
      'oauth_firstname_field' => 'given_name',
      'oauth_lastname_field' => 'family_name',
      'oauth_update_existing' => '1',
      'oauth_auto_create' => '0'
    }
  end
  let(:created_users) { [] }

  after do
    created_users.each do |user|
      user.update_columns(admin: false)
      User.find_by(id: user.id)&.destroy
    end
  end

  def create_user(login: "sso_#{SecureRandom.hex(4)}", mail: nil, **attributes)
    user = User.new({ firstname: 'First', lastname: 'Last', language: 'en' }.merge(attributes))
    user.login = login
    user.mail = mail || "#{SecureRandom.hex(4)}@example.net"
    user.password = user.password_confirmation = 'Passw0rd!Passw0rd'
    user.save!
    created_users << user
    user
  end

  # Runs the login as the browser does: authorize, then the callback. Claims
  # that are nil are left out of the id_token.
  def sso_login(user_info, claims: {}, header: {}, key: rsa_key, algorithm: 'RS256')
    session.delete(:user_id)
    Setting.plugin_bless_this_redmine_sso = settings
    get :authorize
    query = Rack::Utils.parse_nested_query(URI.parse(response.location).query)
    payload = {
      'iss' => issuer, 'aud' => 'cid', 'sub' => user_info['sub'], 'nonce' => query['nonce'],
      'iat' => Time.now.to_i, 'exp' => Time.now.to_i + 300
    }.merge(claims).compact
    token = JWT.encode(payload, key, algorithm, { kid: jwk.kid }.merge(header))
    allow(controller).to receive(:exchange_code_for_token).and_return('access_token' => 'at', 'id_token' => token)
    allow(controller).to receive(:load_jwks_keys).and_return([jwk.export])
    allow(controller).to receive(:get_user_info).and_return(user_info)
    get :callback, params: { state: query['state'], code: 'code' }
  end

  def message(key, **options)
    I18n.t(key, scope: :bless_this_redmine_sso, **options)
  end

  it 'signs in the user named by the configured login field' do
    user = create_user
    sso_login({ 'sub' => 's-1', 'preferred_username' => user.login })
    expect(session[:user_id]).to eq(user.id)
    expect(response).to redirect_to(my_page_path)
  end

  describe 'the login field' do
    it 'does not use the display name when the configured field is absent' do
      user = create_user
      sso_login({ 'sub' => 's-1', 'name' => user.login })
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to eq(message(:flash_login_field_missing, fields: 'preferred_username'))
      expect(response).to redirect_to(signin_path)
    end

    it 'marks the refusal, so that SSO-only mode shows it' do
      sso_login({ 'sub' => 's-1' })
      expect(flash[:oauth_refused]).to be(true)
    end

    ['name,preferred_username,sub,login,userPrincipalName', 'name, preferred_username, sub'].each do |former|
      it "does not use the display name when it is there from an earlier version (#{former})" do
        settings['oauth_login_field'] = former
        user = create_user
        other = create_user
        sso_login({ 'sub' => 's-1', 'name' => user.login, 'preferred_username' => other.login })
        expect(session[:user_id]).to eq(other.id)
      end
    end

    %w[userPrincipalName upn email sub employee_code name].each do |field|
      it "can be #{field}, chosen by the administrator" do
        settings['oauth_login_field'] = field
        user = create_user(login: "chosen.#{SecureRandom.hex(4)}@example.net")
        sso_login({ 'sub' => 's-1', 'preferred_username' => 'someone.else', field => user.login })
        expect(session[:user_id]).to eq(user.id)
      end
    end

    it 'does not fall back to a field that is not configured' do
      settings['oauth_login_field'] = 'userPrincipalName'
      user = create_user
      %w[preferred_username login].each do |field|
        sso_login({ 'sub' => 's-1', field => user.login })
        expect(session[:user_id]).to be_nil, "#{field} was used"
      end
    end

    it 'leaves the mail address of the account alone when the login is refused' do
      user = create_user
      expect { sso_login({ 'sub' => 's-1', 'name' => user.login, 'email' => 'other@example.net' }) }
        .not_to(change { User.find(user.id).mail })
    end

    it 'is not name by default' do
      defaults = Setting.available_settings['plugin_bless_this_redmine_sso']['default']
      expect(defaults['oauth_login_field'].split(',')).to eq(%w[preferred_username sub login userPrincipalName])
    end
  end
  describe 'the issuer' do
    let(:tenant) { '11111111-2222-3333-4444-555555555555' }

    it 'is required to start a login' do
      settings['oauth_expected_issuer'] = ''
      Setting.plugin_bless_this_redmine_sso = settings
      get :authorize
      expect(response).to redirect_to(signin_path)
      expect(flash[:error]).to eq(message(:flash_oauth_not_configured))
    end

    it 'is required to accept an id_token' do
      user = create_user
      Setting.plugin_bless_this_redmine_sso = settings.merge('oauth_expected_issuer' => '')
      token = JWT.encode({ 'iss' => 'https://other.example.com', 'aud' => 'cid', 'sub' => 's-1',
                           'exp' => Time.now.to_i + 300 }, rsa_key, 'RS256', kid: jwk.kid)
      allow(controller).to receive(:exchange_code_for_token).and_return('access_token' => 'at', 'id_token' => token)
      allow(controller).to receive(:load_jwks_keys).and_return([jwk.export])
      allow(controller).to receive(:get_user_info).and_return('sub' => 's-1', 'preferred_username' => user.login)
      get :callback, params: { state: 'st', code: 'code' }, session: { oauth_state: 'st' }
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to include(message(:error_id_token_invalid_issuer))
    end

    %w[common organizations consumers example.onmicrosoft.com].each do |name|
      it "of Microsoft cannot be #{name}" do
        settings['oauth_expected_issuer'] = "https://login.microsoftonline.com/#{name}/v2.0"
        Setting.plugin_bless_this_redmine_sso = settings
        get :authorize
        expect(response).to redirect_to(signin_path)
        expect(BlessThisRedmineSso::Connection.problems(settings))
          .to eq([message(:problem_issuer_tenant, setting: message(:label_expected_issuer))])
      end
    end

    context 'of one Microsoft tenant' do
      let(:issuer) { "https://login.microsoftonline.com/#{tenant}/v2.0" }
      let(:user_info) { { 'sub' => 's-1', 'preferred_username' => create_user.login } }
      let(:oid) { SecureRandom.uuid }

      it 'accepts a token of that tenant' do
        sso_login(user_info, claims: { 'tid' => tenant, 'oid' => oid })
        expect(session[:user_id]).to eq(created_users.last.id)
      end

      it 'refuses a token that names another tenant' do
        sso_login(user_info, claims: { 'tid' => SecureRandom.uuid, 'oid' => oid })
        expect(session[:user_id]).to be_nil
        expect(flash[:error]).to include(message(:error_id_token_invalid_tenant))
      end

      it 'refuses a token without a tenant' do
        sso_login(user_info, claims: { 'oid' => oid })
        expect(session[:user_id]).to be_nil
        expect(flash[:error]).to include(message(:error_id_token_missing_claim, claim: 'tid'))
      end
    end
  end

  describe 'the provider addresses' do
    { 'oauth_token_url' => :label_token_url, 'oauth_userinfo_url' => :label_userinfo_url, 'oauth_jwks_url' => :label_jwks_url }
      .each do |setting, label|
        it "need https: #{setting}" do
          settings[setting] = 'http://id.example.com/path'
          Setting.plugin_bless_this_redmine_sso = settings
          get :authorize
          expect(response).to redirect_to(signin_path)
          expect(BlessThisRedmineSso::Connection.problems(settings)).to eq([message(:problem_insecure_url, setting: message(label))])

          settings[setting] = 'http://localhost:8082/path'
          expect(BlessThisRedmineSso::Connection.problems(settings)).to be_empty
        end
      end

    it 'are not contacted without https' do
      settings.merge!('oauth_token_url' => 'http://id.example.com/token', 'oauth_userinfo_url' => 'http://id.example.com/me')
      Setting.plugin_bless_this_redmine_sso = settings
      expect(Net::HTTP).not_to receive(:new)
      expect { controller.send(:exchange_code_for_token, 'code') }.to raise_error(/not an https/)
      expect { controller.send(:get_user_info, 'at') }.to raise_error(/not an https/)
      expect { controller.send(:load_jwks_keys, 'http://id.example.com/jwks') }.to raise_error(/not an https/)
    end
  end

  describe 'the nonce' do
    it 'refuses an id_token of another login attempt' do
      user = create_user
      sso_login({ 'sub' => 's-1', 'preferred_username' => user.login }, claims: { 'nonce' => 'other' })
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to include(message(:error_id_token_invalid_nonce))
    end

    it 'refuses an id_token without one' do
      user = create_user
      sso_login({ 'sub' => 's-1', 'preferred_username' => user.login }, claims: { 'nonce' => nil })
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to include(message(:error_id_token_invalid_nonce))
    end

    it 'is new for every login and used once' do
      Setting.plugin_bless_this_redmine_sso = settings
      sent = Array.new(2) do
        get :authorize
        Rack::Utils.parse_nested_query(URI.parse(response.location).query)['nonce']
      end
      expect(sent).to all(match(/\A\h{32}\z/))
      expect(sent.uniq.size).to eq(2)

      sso_login({ 'sub' => 's-1', 'preferred_username' => create_user.login })
      expect(session[:oauth_nonce]).to be_nil
    end
  end

  it 'uses PKCE by default' do
    expect(Setting.available_settings['plugin_bless_this_redmine_sso']['default']['oauth_pkce']).to be(true)
  end

  describe 'the id_token' do
    %w[exp sub].each do |claim|
      it "needs the claim #{claim}" do
        user = create_user
        sso_login({ 'sub' => 's-1', 'preferred_username' => user.login }, claims: { claim => nil })
        expect(session[:user_id]).to be_nil
        expect(flash[:error]).to include(message(:error_id_token_missing_claim, claim: claim))
      end
    end

    it 'is not accepted with the client secret as key when the provider publishes keys' do
      user = create_user
      sso_login({ 'sub' => 's-1', 'preferred_username' => user.login }, key: settings['oauth_client_secret'], algorithm: 'HS256')
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to include(message(:error_id_token_unsupported_algorithm, algorithm: 'HS256'))
    end

    it 'is accepted with the client secret as key when no keys address is set' do
      settings['oauth_jwks_url'] = ''
      user = create_user
      sso_login({ 'sub' => 's-1', 'preferred_username' => user.login }, key: settings['oauth_client_secret'], algorithm: 'HS256')
      expect(session[:user_id]).to eq(user.id)
    end
  end

  describe 'matching by email' do
    let(:user) { create_user }

    before { settings['oauth_match_by_email'] = '1' }

    it 'needs an address that the provider has verified' do
      [{}, { 'email_verified' => false }, { 'email_verified' => 'false' }].each do |verified|
        sso_login({ 'sub' => 's-1', 'preferred_username' => 'unknown', 'email' => user.mail }.merge(verified))
        expect(session[:user_id]).to be_nil, verified.inspect
        expect(flash[:error]).to eq(message(:flash_authentication_failed))
      end
    end

    it 'does not take the verification for an address from another field' do
      settings['oauth_email_field'] = 'mail'
      sso_login({ 'sub' => 's-1', 'preferred_username' => 'unknown', 'mail' => user.mail, 'email' => 'x@example.net', 'email_verified' => true })
      expect(session[:user_id]).to be_nil
    end

    it 'finds the user by a verified address' do
      sso_login({ 'sub' => 's-1', 'preferred_username' => 'unknown', 'email' => user.mail.upcase, 'email_verified' => true })
      expect(session[:user_id]).to eq(user.id)
    end
  end

  # MySQL and MariaDB compare without accents, PostgreSQL does not.
  describe 'a login or address that differs in an accent' do
    let(:user) { create_user(login: "sso_accent_#{SecureRandom.hex(4)}", mail: "accent_#{SecureRandom.hex(4)}@example.net") }

    %w[0 1].each do |case_insensitive|
      it "is another login (case-insensitive matching: #{case_insensitive})" do
        settings['oauth_case_insensitive_login'] = case_insensitive
        sso_login({ 'sub' => 's-1', 'preferred_username' => user.login.sub('accent', 'accént') })
        expect(session[:user_id]).to be_nil
      end
    end

    it 'is another address' do
      settings['oauth_match_by_email'] = '1'
      sso_login({ 'sub' => 's-1', 'preferred_username' => 'unknown', 'email' => user.mail.sub('accent', 'accént'), 'email_verified' => true })
      expect(session[:user_id]).to be_nil
    end
  end

  it 'changes nothing on a locked account' do
    user = create_user
    user.update!(status: User::STATUS_LOCKED)
    sso_login({ 'sub' => 's-1', 'preferred_username' => user.login, 'given_name' => 'New', 'email' => 'new@example.net' })
    expect(session[:user_id]).to be_nil
    expect(flash[:error]).to eq(message(:flash_user_inactive))
    expect(User.find(user.id)).to have_attributes(firstname: 'First', mail: user.mail, last_login_on: nil)
  end

  describe 'the identity at the provider' do
    let(:user) { create_user }
    let(:logged) { [] }

    def identities(user)
      SsoIdentity.where(user_id: user.id).pluck(:issuer, :subject)
    end

    def login_as(subject, login, claims: {}, **user_info)
      sso_login({ 'sub' => subject, 'preferred_username' => login }.merge(user_info.stringify_keys), claims: claims)
      session[:user_id]
    end

    it 'is linked to the existing account at the first login' do
      expect(login_as('s-1', user.login)).to eq(user.id)
      expect(identities(user)).to eq([[issuer, 's-1']])
    end

    it 'keeps its account when the login at the provider changes' do
      login_as('s-1', user.login)
      other = create_user
      expect(login_as('s-1', "renamed_#{user.login}")).to eq(user.id)
      expect(login_as('s-1', other.login)).to eq(user.id)
      expect(login_as('s-1', nil)).to eq(user.id)
      expect(User.find(user.id).login).to eq(user.login)
      expect(identities(other)).to be_empty
    end

    it 'does not get the account of another identity with the same login' do
      settings['oauth_auto_create'] = '1'
      login_as('s-1', user.login)
      expect { expect(login_as('s-2', user.login, email: 'other@example.net', given_name: 'Other')).to be_nil }
        .not_to(change { [User.count, User.find(user.id).attributes, User.find(user.id).mail, identities(user)] })
      expect(flash[:error]).to eq(message(:flash_identity_conflict))
      expect(response).to redirect_to(signin_path)
    end

    it 'does not get the account of another identity with the same verified address' do
      settings['oauth_match_by_email'] = '1'
      login_as('s-1', user.login)
      expect(login_as('s-2', 'unknown', email: user.mail, email_verified: true)).to be_nil
      expect(flash[:error]).to eq(message(:flash_identity_conflict))
    end

    it 'is case sensitive' do
      login_as('abc', user.login)
      expect(login_as('ABC', user.login)).to be_nil
      other = create_user
      expect(login_as('ABC', other.login)).to eq(other.id)
      expect(login_as('abc', other.login)).to eq(user.id)
    end

    it 'is not the same one at another issuer' do
      login_as('s-1', user.login)
      settings['oauth_expected_issuer'] = 'https://other.example.com'
      other = create_user
      expect(login_as('s-1', other.login, claims: { 'iss' => 'https://other.example.com' })).to eq(other.id)
    end

    it 'does not get into a locked account, which stays as it is' do
      login_as('s-1', user.login)
      user.update!(status: User::STATUS_LOCKED)
      expect(login_as('s-1', 'renamed', given_name: 'New')).to be_nil
      expect(flash[:error]).to eq(message(:flash_user_inactive))
      expect(User.find(user.id).firstname).to eq('First')
    end

    it 'is not linked to a locked account' do
      user.update!(status: User::STATUS_LOCKED)
      login_as('s-1', user.login)
      expect(identities(user)).to be_empty
    end

    it 'is linked to an account that is created for it' do
      settings['oauth_auto_create'] = '1'
      login = "sso_new_#{SecureRandom.hex(4)}"
      login_as('s-new', login, email: "#{login}@example.net", given_name: 'New', family_name: 'User')
      created_users << User.find_by_login(login)
      expect(identities(created_users.last)).to eq([[issuer, 's-new']])
    end

    it 'is refused when the user info is about someone else' do
      sso_login({ 'sub' => 's-2', 'preferred_username' => user.login }, claims: { 'sub' => 's-1' })
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to eq(message(:flash_identity_mismatch))
      expect(identities(user)).to be_empty
    end

    it 'is refused when the user info does not say who it is about' do
      sso_login({ 'preferred_username' => user.login }, claims: { 'sub' => 's-1' })
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to eq(message(:flash_identity_mismatch))
    end

    it 'is linked by the login that arrives while the same person signs in elsewhere' do
      expect(SsoIdentity).to receive(:user_for).and_wrap_original do |original, key|
        SsoIdentity.create!(key.merge(user: user)) if SsoIdentity.where(key).empty?
        SsoIdentity.where(key).many? ? original.call(key) : nil
      end.ordered
      expect(SsoIdentity).to receive(:user_for).and_call_original.ordered
      expect(login_as('s-1', user.login)).to eq(user.id)
    end

    [[true, 'admin'], [false, 'user']].each do |admin, word|
      it "is written to the log once (#{word})" do
        allow(Rails.logger).to receive(:info) { |text = nil| logged << text.to_s }
        user.update_columns(admin: admin)
        2.times { login_as('s-1', user.login) }
        expect(logged.grep(/linked:/)).to match([/\ASSO #{word} linked: '#{user.login}' \(id #{user.id}\) to subject "s-1" of #{issuer}/])
      end
    end

    describe 'at Microsoft' do
      let(:tenant) { '11111111-2222-3333-4444-555555555555' }
      let(:issuer) { "https://login.microsoftonline.com/#{tenant}/v2.0" }
      let(:oid) { SecureRandom.uuid }
      let(:entra) { { 'tid' => tenant, 'oid' => oid } }

      before { settings['oauth_login_field'] = 'userPrincipalName' }

      it 'is the object id, which is the same for every application' do
        sso_login({ 'id' => oid, 'userPrincipalName' => user.login }, claims: entra.merge('sub' => 'pairwise-1'))
        expect(session[:user_id]).to eq(user.id)
        expect(identities(user)).to eq([[issuer, oid]])

        sso_login({ 'id' => oid, 'userPrincipalName' => 'renamed' }, claims: entra.merge('sub' => 'pairwise-2'))
        expect(session[:user_id]).to eq(user.id)
      end

      it 'is refused when the user info has another object id' do
        sso_login({ 'id' => SecureRandom.uuid, 'userPrincipalName' => user.login }, claims: entra.merge('sub' => 'pairwise-1'))
        expect(session[:user_id]).to be_nil
        expect(flash[:error]).to eq(message(:flash_identity_mismatch))
      end

      it 'is refused without an object id' do
        sso_login({ 'sub' => 's-1', 'userPrincipalName' => user.login }, claims: { 'tid' => tenant })
        expect(session[:user_id]).to be_nil
        expect(flash[:error]).to include(message(:error_id_token_missing_claim, claim: 'oid'))
      end
    end
  end

  describe 'only accounts with one authentication mode' do
    let(:mode) { AuthSource.create!(name: "Mode #{SecureRandom.hex(4)}") }
    let(:other_mode) { AuthSource.create!(name: "Mode #{SecureRandom.hex(4)}") }
    let(:new_login) { "sso_new_#{SecureRandom.hex(4)}" }

    before { settings['oauth_auth_source_id'] = mode.id.to_s }

    after do
      created_users.each(&:destroy)
      created_users.clear
      [mode, other_mode].each(&:destroy)
    end

    def new_identity(login, **user_info)
      sso_login({ 'sub' => 's-1', 'preferred_username' => login, 'email' => "#{login}@example.net",
                  'given_name' => 'New', 'family_name' => 'User' }.merge(user_info.stringify_keys))
      created_users << User.find_by_login(login) unless created_users.map(&:login).include?(login) || User.find_by_login(login).nil?
      session[:user_id]
    end

    it 'is off by default' do
      expect(Setting.available_settings['plugin_bless_this_redmine_sso']['default']['oauth_auth_source_id']).to eq('')
      settings['oauth_auth_source_id'] = ''
      users = [create_user, create_user(auth_source_id: mode.id)]
      expect(users.map.with_index { |user, i| new_identity(user.login, sub: "s-#{i}") }).to eq(users.map(&:id))
    end

    it 'links an account with that mode' do
      user = create_user(auth_source_id: mode.id)
      expect(new_identity(user.login)).to eq(user.id)
      expect(user.sso_identities.pluck(:subject)).to eq(['s-1'])
    end

    it 'does not link another account with the same login' do
      [create_user, create_user(auth_source_id: other_mode.id)].each do |user|
        expect { expect(new_identity(user.login)).to be_nil }.not_to(change { User.find(user.id).attributes })
        expect(user.sso_identities).to be_empty
        expect(flash[:error]).to eq(message(:flash_authentication_failed))
      end
    end

    it 'does not link another account with the same verified address' do
      settings['oauth_match_by_email'] = '1'
      user = create_user
      expect(new_identity(new_login, email: user.mail, email_verified: true)).to be_nil
      expect(user.sso_identities).to be_empty
      user.update!(auth_source_id: mode.id)
      expect(new_identity(new_login, email: user.mail, email_verified: true)).to eq(user.id)
    end

    it 'does not make a second account next to another one with the same login' do
      settings['oauth_auto_create'] = '1'
      user = create_user
      expect { expect(new_identity(user.login)).to be_nil }.not_to(change(User, :count))
      expect(user.sso_identities).to be_empty
      expect(flash[:error]).to eq(message(:flash_authentication_failed))
    end

    it 'keeps an account working that is linked already' do
      user = create_user
      SsoIdentity.link(user, issuer: issuer, subject: 's-1')
      expect(new_identity(user.login)).to eq(user.id)
    end

    it 'gives a new account the mode and no password' do
      settings['oauth_auto_create'] = '1'
      expect(new_identity(new_login)).to eq(created_users.last.id)
      expect(created_users.last).to have_attributes(auth_source_id: mode.id, hashed_password: '')
      expect(created_users.last.change_password_allowed?).to be(false)
    end

    it 'neither links nor creates when the mode does not exist any more' do
      settings['oauth_auto_create'] = '1'
      user = create_user
      mode.destroy
      expect { [user.login, new_login].each { |login| expect(new_identity(login)).to be_nil } }.not_to(change(User, :count))
      expect(user.sso_identities).to be_empty
    end

    it 'gives the default groups to a new account, not to one that is linked' do
      group = Group.create!(lastname: "Group #{SecureRandom.hex(4)}")
      settings.merge!('oauth_auto_create' => '1', 'oauth_default_groups' => group.id.to_s)
      user = create_user(auth_source_id: mode.id)
      new_identity(user.login)
      new_identity(new_login, sub: 's-2')
      expect(group.reload.users.map(&:login)).to eq([new_login])
      2.times { |i| new_identity(created_users[i].login, sub: "s-#{i + 1}") }
      expect(group.reload.users.map(&:login)).to eq([new_login])
      group.destroy
    end
  end

  describe 'creating accounts' do
    it 'is off by default' do
      expect(Setting.available_settings['plugin_bless_this_redmine_sso']['default']['oauth_auto_create']).to be(false)
    end

    it 'stays on where it was saved as on' do
      settings['oauth_auto_create'] = '1'
      login = "sso_new_#{SecureRandom.hex(4)}"
      sso_login({ 'sub' => SecureRandom.hex(8), 'preferred_username' => login, 'email' => "#{login}@example.net", 'given_name' => 'New', 'family_name' => 'User' })
      created_users << User.find_by_login(login)
      expect(session[:user_id]).to eq(created_users.last.id)
    end
  end
end
