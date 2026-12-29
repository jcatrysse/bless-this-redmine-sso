# frozen_string_literal: true

require_relative '../rails_helper'
require 'jwt'
require 'rotp'
require 'securerandom'

# Two companies with a tenant of their own, over the real routes and sessions;
# only the HTTP calls to the providers are replaced. An account belongs to one
# provider (Jan, 2026-12-29).
RSpec.describe 'Signing in with several providers', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:password) { 'Passw0rd!Passw0rd' }
  let(:mode_a) { AuthSource.create!(name: "Mode A #{SecureRandom.hex(4)}") }
  let(:mode_b) { AuthSource.create!(name: "Mode B #{SecureRandom.hex(4)}") }
  let(:changes) { {} }
  let(:a) { configure_sso(settings('a').merge('oauth_auth_source_id' => mode_a.id.to_s)) }
  let(:b) { add_sso_provider(settings('b').merge('oauth_auth_source_id' => mode_b.id.to_s)) }
  let(:first_user_id) { User.maximum(:id) }

  before do
    first_user_id
    [a, b].each { |provider| raise provider.errors.full_messages.join unless provider.valid? }
  end

  after do
    travel_back
    User.where(id: (first_user_id + 1)..).find_each(&:destroy)
    [mode_a, mode_b].each(&:destroy)
  end

  def settings(name)
    host = "https://#{name}.example.com"
    { 'oauth_enabled' => '1', 'oauth_provider_name' => "Company #{name.upcase}", 'oauth_client_id' => "cid-#{name}",
      'oauth_client_secret' => secret(name), 'oauth_authorize_url' => "#{host}/authorize", 'oauth_token_url' => "#{host}/token",
      'oauth_userinfo_url' => "#{host}/userinfo", 'oauth_expected_issuer' => host, 'oauth_login_field' => 'preferred_username',
      'oauth_email_field' => 'email', 'oauth_firstname_field' => 'given_name', 'oauth_lastname_field' => 'family_name',
      'oauth_match_by_email' => '1', 'oauth_bypass_twofa' => '1' }.merge(changes)
  end

  def secret(name)
    "client-secret-of-provider-#{name}-xxxxxxx"
  end

  def create_user(auth_source: nil, **attributes)
    user = User.new({ firstname: 'First', lastname: 'Last', language: 'en' }.merge(attributes))
    user.login = "sso_#{SecureRandom.hex(4)}"
    user.mail = "#{user.login}@example.net"
    user.password = user.password_confirmation = password
    user.auth_source_id = auth_source&.id
    user.save!
    user
  end

  def start_at(provider, **params)
    get '/oauth/sso/authorize', params: { provider: provider.id, **params }
    @sent = URI.parse(response.location)
    @query = Rack::Utils.parse_nested_query(@sent.query)
  end

  # The provider sends the browser back with a token of its own.
  def come_back_from(name, subject, info = {}, claims = {})
    token = JWT.encode({ 'iss' => "https://#{name}.example.com", 'aud' => "cid-#{name}", 'sub' => subject, 'nonce' => @query['nonce'],
                         'exp' => Time.now.to_i + 300, 'auth_time' => Time.now.to_i }.merge(claims), secret(name), 'HS256')
    allow_any_instance_of(OauthController).to receive(:exchange_code_for_token).and_return('access_token' => 'at', 'id_token' => token)
    allow_any_instance_of(OauthController).to receive(:get_user_info).and_return({ 'sub' => subject }.merge(info))
    get '/oauth/callback', params: { state: @query['state'], code: 'code' }
  end

  def sign_in(provider, subject, user, **info)
    reset!
    start_at(provider)
    come_back_from(provider.name[-1].downcase, subject,
                   { 'preferred_username' => user.login, 'email' => user.mail, 'email_verified' => true }.merge(info.stringify_keys))
    session[:user_id]
  end

  def identities(user)
    SsoIdentity.where(user_id: user.id).pluck(:issuer, :subject)
  end

  def message(key, **)
    I18n.t(key, scope: :bless_this_redmine_sso, **)
  end

  it 'goes to the provider of the button, with its own registration' do
    [[a, 'a'], [b, 'b']].each do |provider, name|
      start_at(provider)
      expect([@sent.host, @query['client_id'], @query['redirect_uri']]).to eq(["#{name}.example.com", "cid-#{name}", 'http://www.example.com/oauth/callback'])
    end
  end

  it 'signs everybody in at their own provider' do
    users = { a => create_user(auth_source: mode_a), b => create_user(auth_source: mode_b) }
    2.times do
      users.each { |provider, user| expect(sign_in(provider, 's-1', user)).to eq(user.id) }
    end
    expect(users.values.map { |user| identities(user) }).to eq([[['https://a.example.com', 's-1']], [['https://b.example.com', 's-1']]])
  end

  it 'asks where to sign in when that is not said' do
    get '/oauth/sso/authorize', params: { back_url: '/projects' }
    expect(response).to redirect_to('/login?back_url=%2Fprojects')
    expect(session[:oauth_state]).to be_nil

    b.update!(active: false)
    get '/oauth/sso/authorize'
    expect(response.location).to start_with('https://a.example.com/authorize?')
  end

  describe 'an account of provider A' do
    let(:user) { create_user(auth_source: mode_a) }

    def expect_refusal(error = message(:flash_authentication_failed))
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to eq(error)
      expect(response).to redirect_to('/login')
    end

    it 'is not linked to an identity of B with the same login and the same verified address' do
      sign_in(b, 's-1', user)
      expect_refusal
      sign_in(b, 's-1', user, preferred_username: 'somebody-else')
      expect_refusal
      expect(identities(user)).to be_empty
    end

    it 'does not take over anything from B, linked or not' do
      expect(sign_in(a, 's-1', user)).to eq(user.id)
      before = User.find(user.id).attributes
      ['s-1', 's-2'].each do |subject|
        sign_in(b, subject, user, given_name: 'Taken')
        expect_refusal
      end
      expect(User.find(user.id).attributes).to eq(before)
      expect(identities(user)).to eq([['https://a.example.com', 's-1']])
      expect(sign_in(a, 's-1', user)).to eq(user.id)
    end

    it 'is refused even when it has an identity of B' do
      SsoIdentity.link(user, issuer: 'https://b.example.com', subject: 's-1')
      sign_in(b, 's-1', user)
      expect_refusal(message(:flash_identity_conflict))
    end

    it 'has no second account at B with the same login or address' do
      b.update!(auto_create: true)
      user
      expect do
        sign_in(b, 's-1', user, given_name: 'Same', family_name: 'Login')
        expect_refusal
        sign_in(b, 's-1', user, preferred_username: "#{user.login}_b", given_name: 'Same', family_name: 'Address')
        expect_refusal
      end.not_to(change(User, :count))
      expect(identities(user)).to be_empty
    end

    it 'gets an account of its own at B with another login and address' do
      b.update!(auto_create: true)
      expect(sign_in(a, 's-1', user)).to eq(user.id)
      other = User.find(sign_in(b, 's-1', user, preferred_username: "#{user.login}_b", email: "b.#{user.mail}",
                                              given_name: 'Same', family_name: 'Person'))
      expect(other).not_to eq(user)
      expect(other.auth_source_id).to eq(mode_b.id)
      expect([identities(user), identities(other)]).to eq([[['https://a.example.com', 's-1']], [['https://b.example.com', 's-1']]])
    end

    it 'cannot sign in while A is not active, at A or at B' do
      sign_in(a, 's-1', user)
      a.update!(active: false)
      reset!
      start_at(a)
      expect_refusal(message(:flash_oauth_not_configured))
      sign_in(b, 's-1', user)
      expect_refusal
      a.update!(active: true)
      expect(sign_in(a, 's-1', user)).to eq(user.id)
    end

    it 'cannot sign in at another provider after A is deleted, whatever that one takes' do
      unlinked = create_user(auth_source: mode_a)
      without_mode = create_user
      a.update!(accounts: 'internal')
      sign_in(a, 's-3', without_mode)
      sign_in(a, 's-1', user.tap { |u| u.update!(auth_source_id: nil) })
      a.destroy
      %w[any internal].each do |accounts|
        b.update!(accounts: accounts)
        [[user, 's-1'], [without_mode, 's-3'], [without_mode, 's-4']].each do |account, subject|
          sign_in(b, subject, account)
          expect_refusal(message(:flash_identity_conflict))
        end
      end
      sign_in(b, 's-5', unlinked)
      expect_refusal
      b.update!(accounts: 'own')
      sign_in(b, 's-1', user)
      expect_refusal
    end
  end

  describe 'an answer of the wrong provider' do
    let(:user) { create_user(auth_source: mode_a) }

    it 'is refused, because the token has another issuer' do
      sign_in(a, 's-1', user)
      # Even with the same secret and client ID at both.
      a.update!(client_secret: secret('b'), expected_client_id: 'cid-b')
      reset!
      start_at(a)
      come_back_from('b', 's-1', 'preferred_username' => user.login)
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to include(message(:error_id_token_invalid_issuer))
    end

    it 'is refused when it claims the issuer of A, because the secret is that of B' do
      sign_in(a, 's-1', user)
      reset!
      start_at(b)
      come_back_from('b', 's-1', { 'preferred_username' => user.login }, 'iss' => 'https://a.example.com')
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to include(message(:error_id_token_invalid_issuer))
      start_at(a)
      come_back_from('b', 's-1', { 'preferred_username' => user.login }, 'iss' => 'https://a.example.com', 'aud' => 'cid-a')
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to include(message(:error_id_token_signature))
    end

    it 'is refused after the provider was turned off meanwhile' do
      sign_in(a, 's-1', user)
      reset!
      start_at(a)
      a.update!(active: false)
      come_back_from('a', 's-1', 'preferred_username' => user.login)
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to eq(message(:flash_oauth_not_configured))
    end
  end

  it 'refuses a provider that does not exist' do
    ['0', 'x', ''].each do |id|
      get '/oauth/sso/authorize', params: { provider: id }
      expect(URI.parse(response.location).path).to eq('/login'), "provider #{id.inspect} went to #{response.location}"
    end
  end

  describe 'SSO-only mode' do
    before { Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '1', 'oauth_sso_only' => '1' } }

    def buttons
      Nokogiri::HTML(response.body).css('#oauth-login form').map { |form| form.at_css('input[type=submit]')['value'] }
    end

    it 'shows a page to choose the provider, without a password' do
      get '/login', params: { back_url: '/projects' }
      expect(response).to have_http_status(:ok)
      expect(buttons).to eq(['Login with Company A', 'Login with Company B'])
      page = Nokogiri::HTML(response.body)
      expect(page.css('#oauth-login input[name=back_url]').pluck('value')).to eq(['/projects'] * 2)
      expect(page.css('input[type=password]')).to be_empty
    end

    it 'goes straight to the only active provider' do
      b.update!(active: false)
      get '/login'
      expect(response).to redirect_to('/oauth/sso/authorize')
      follow_redirect!
      expect(response.location).to start_with('https://a.example.com/authorize?')
    end

    it 'does not take a password, and says so without a loop when no provider is left' do
      user = create_user
      post '/login', params: { username: user.login, password: password }
      expect(session[:user_id]).to be_nil
      SsoProvider.update_all(active: false)
      get '/login'
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(message(:text_no_provider))
    end

    it 'shows the page after a refused login' do
      sign_in(b, 's-1', create_user(auth_source: mode_a))
      follow_redirect!
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css('#flash_error').text).to include(message(:flash_authentication_failed))
      expect(buttons.size).to eq(2)
    end
  end

  describe 'two-factor authentication' do
    let(:changes) { { 'oauth_bypass_twofa' => '0' } }
    let(:key) { ROTP::Base32.random_base32 }
    let(:user) { create_user(auth_source: mode_a).tap { |u| u.update!(twofa_scheme: 'totp', twofa_totp_key: key) } }

    around do |example|
      before = Setting.twofa
      Setting.twofa = '1'
      example.run
    ensure
      Setting.twofa = before
    end

    it 'is asked where the provider does not bypass it' do
      sign_in(a, 's-1', user)
      expect(session[:user_id]).to be_nil
      expect(response).to redirect_to('/account/twofa/confirm')
      a.update!(bypass_twofa: true)
      expect(sign_in(a, 's-1', user)).to eq(user.id)
    end

    it 'does not sign in at a provider that was turned off while the code was asked' do
      sign_in(a, 's-1', user)
      a.update!(active: false)
      post '/account/twofa', params: { twofa_code: ROTP::TOTP.new(key).now }
      expect(session[:user_id]).to be_nil
      expect(flash[:error]).to eq(message(:flash_oauth_not_configured))
      expect(identities(user)).to be_empty
    end
  end

  describe 'confirming sudo mode' do
    let(:user) { create_user(auth_source: mode_b) }

    before do
      allow(Redmine::SudoMode).to receive(:enabled?).and_return(true)
      sign_in(b, 's-1', user)
      travel 16.minutes
      @sudo_before = session[:sudo_timestamp]
      put '/my/account', params: { pref: { time_zone: 'Brussels' } }
    end

    def button
      Nokogiri::HTML(response.body).at_css('#sso-sudo-submit')
    end

    def press_button
      form = Nokogiri::HTML(response.body).at_css('#sso-sudo-form')
      post '/oauth/sudo', params: form.css('input[name]').to_h { |input| [input['name'], input['value']] }
      @sent = URI.parse(response.location)
      @query = Rack::Utils.parse_nested_query(@sent.query)
    end

    it 'goes to the provider of the identity' do
      expect(button['value']).to eq('Confirm with Company B')
      press_button
      expect([@sent.host, @query['client_id']]).to eq(['b.example.com', 'cid-b'])
      come_back_from('b', 's-1')
      expect(session[:sudo_timestamp]).to be > @sudo_before
    end

    it 'does not accept a sign-in at another provider' do
      press_button
      come_back_from('a', 's-1')
      expect(session[:sudo_timestamp]).to eq(@sudo_before)
    end

    it 'counts only at the provider that it was asked at' do
      press_button
      SsoIdentity.where(user_id: user.id).update_all(issuer: a.identity_issuer)
      come_back_from('a', 's-1')
      expect(response).to have_http_status(:forbidden)
      expect(session[:sudo_timestamp]).to eq(@sudo_before)
    end

    it 'has no button when the provider of the identity is not active or gone' do
      press_button
      b.update!(active: false)
      put '/my/account', params: { pref: { time_zone: 'Brussels' } }
      expect(response.body).to include('sudo_password')
      expect(button).to be_nil
      come_back_from('b', 's-1')
      expect(response).to have_http_status(:forbidden)
      expect(session[:sudo_timestamp]).to eq(@sudo_before)
      b.destroy
      put '/my/account', params: { pref: { time_zone: 'Brussels' } }
      expect(button).to be_nil
    end
  end
end
