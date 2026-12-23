# frozen_string_literal: true

require_relative '../rails_helper'
require 'jwt'
require 'rotp'
require 'securerandom'

# The whole way through core's two-factor step after an SSO login, over the
# real routes and sessions; only the HTTP calls to the provider are replaced.
RSpec.describe 'Two-factor authentication after an SSO login', type: :request do
  let(:secret) { 'client-secret-of-32-characters-xx' }
  let(:totp_key) { ROTP::Base32.random_base32 }
  let(:user) do
    user = User.new(firstname: 'Two', lastname: 'Factor', language: 'en')
    user.login = "sso_2fa_#{SecureRandom.hex(4)}"
    user.mail = "#{user.login}@example.net"
    user.password = user.password_confirmation = 'Passw0rd!Passw0rd'
    user.save!
    user.update!(twofa_scheme: 'totp', twofa_totp_key: totp_key)
    user
  end
  let(:bypass) { '0' }
  let(:new_name) { 'Renamed' }
  let(:about) { nil }
  let(:new_mail) { "new.#{user.login}@example.net" }

  before do
    @twofa_setting = Setting.twofa
    Setting.twofa = '1'
    Setting.plugin_bless_this_redmine_sso = {
      'oauth_enabled' => '1', 'oauth_client_id' => 'cid', 'oauth_client_secret' => secret,
      'oauth_authorize_url' => 'https://id.example.com/authorize', 'oauth_token_url' => 'https://id.example.com/token',
      'oauth_userinfo_url' => 'https://id.example.com/userinfo', 'oauth_expected_issuer' => 'https://id.example.com',
      'oauth_login_field' => 'preferred_username', 'oauth_bypass_twofa' => bypass, 'oauth_update_existing' => '1'
    }
  end

  after do
    user.destroy
    Setting.where(name: 'twofa').delete_all
    Setting.clear_cache
    Setting.twofa = @twofa_setting
  end

  def sso_login(back_url: nil, subject: user.login)
    get '/oauth/sso/authorize', params: { back_url: back_url }.compact
    query = Rack::Utils.parse_nested_query(URI.parse(response.location).query)
    token = JWT.encode({ 'iss' => 'https://id.example.com', 'aud' => 'cid', 'sub' => subject, 'nonce' => query['nonce'],
                         'exp' => Time.now.to_i + 300 }, secret, 'HS256')
    allow_any_instance_of(OauthController).to receive(:exchange_code_for_token).and_return('access_token' => 'at', 'id_token' => token)
    allow_any_instance_of(OauthController).to receive(:get_user_info).and_return(
      'sub' => subject, 'preferred_username' => user.login, 'given_name' => new_name, 'email' => new_mail,
      'about' => about
    )
    get '/oauth/callback', params: { state: query['state'], code: 'code' }
  end

  def signed_in?
    get '/my/page'
    response.status == 200
  end

  it 'asks for the code before the user is signed in, and keeps the page to go back to' do
    sso_login(back_url: '/projects')
    expect(response).to redirect_to('/account/twofa/confirm')
    expect(signed_in?).to be(false)

    get '/account/twofa/confirm'
    expect(response.body).to include('twofa_code')
    post '/account/twofa', params: { twofa_code: ROTP::TOTP.new(totp_key).now }
    expect(response).to redirect_to('/projects')
    expect(signed_in?).to be(true)
  end

  it 'does not sign in with a wrong code' do
    sso_login
    post '/account/twofa', params: { twofa_code: 'wrong' }
    expect(response).to redirect_to('/account/twofa/confirm')
    expect(signed_in?).to be(false)
  end

  def account
    found = User.find(user.id)
    [found.firstname, found.mail, found.bless_this_sso_user?, SsoIdentity.where(user_id: user.id).pluck(:subject),
     found.last_login_on.present?]
  end

  it 'changes the account only when the code is right' do
    before = account
    expect(before).to eq(['Two', "#{user.login}@example.net", false, [], false])
    sso_login
    expect(account).to eq(before)
    post '/account/twofa', params: { twofa_code: 'wrong' }
    expect(account).to eq(before)
    post '/account/twofa', params: { twofa_code: ROTP::TOTP.new(totp_key).now }
    expect(signed_in?).to be(true)
    expect(account).to eq(['Renamed', new_mail, true, [user.login], true])
  end

  it 'forgets an SSO login that stopped at the code when the user signs in with a password' do
    before = account
    sso_login
    post '/login', params: { username: user.login, password: 'Passw0rd!Passw0rd' }
    post '/account/twofa', params: { twofa_code: ROTP::TOTP.new(totp_key).now }
    expect(signed_in?).to be(true)
    expect(account.first(4)).to eq(before.first(4))
  end

  it 'does not ask for the code when the account has another identity' do
    SsoIdentity.create!(user: user, issuer: 'https://id.example.com', subject: 'linked-before')
    sso_login
    expect(response).to redirect_to('/login')
    expect(signed_in?).to be(false)
  end

  it 'refuses when the account gets another identity while the code is asked' do
    sso_login
    SsoIdentity.create!(user: user, issuer: 'https://id.example.com', subject: 'linked-meanwhile')
    post '/account/twofa', params: { twofa_code: ROTP::TOTP.new(totp_key).now }
    expect(response).to redirect_to('/login')
    expect(flash[:error]).to eq(I18n.t('bless_this_redmine_sso.flash_identity_conflict'))
    expect(signed_in?).to be(false)
    expect(account.first).to eq('Two')
  end

  context 'when the profile is not valid' do
    let(:new_name) { 'x' * 300 }

    it 'takes over nothing of it' do
      sso_login
      post '/account/twofa', params: { twofa_code: ROTP::TOTP.new(totp_key).now }
      expect(response).to redirect_to('/login')
      expect(signed_in?).to be(false)
      expect(account.first(3)).to eq(['Two', "#{user.login}@example.net", false])
    end
  end

  context 'with a custom field from the provider' do
    let(:field) { UserCustomField.create!(name: "About #{SecureRandom.hex(4)}", field_format: 'text') }
    let(:about) { 'short' }

    before do
      Setting.plugin_bless_this_redmine_sso =
        Setting.plugin_bless_this_redmine_sso.merge("oauth_custom_field_#{field.id}" => 'about')
    end

    after { field.destroy }

    def login_with_code
      sso_login
      expect(response).to redirect_to('/account/twofa/confirm')
      post '/account/twofa', params: { twofa_code: ROTP::TOTP.new(totp_key).now }
      expect(signed_in?).to be(true)
      expect(account.first).to eq('Renamed')
      User.find(user.id).custom_field_value(field)
    end

    it 'takes it over after the code' do
      expect(login_with_code).to eq('short')
    end

    context 'when it does not fit in the session' do
      let(:about) { SecureRandom.hex(4000) }

      it 'signs in without it' do
        expect(login_with_code).to be_blank
      end
    end
  end

  context 'when the bypass is on' do
    let(:bypass) { '1' }

    it 'signs in without a code' do
      sso_login
      expect(response).to redirect_to('/my/page')
      expect(signed_in?).to be(true)
    end
  end
end
