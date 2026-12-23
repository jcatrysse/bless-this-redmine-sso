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

  before do
    @twofa_setting = Setting.twofa
    Setting.twofa = '1'
    Setting.plugin_bless_this_redmine_sso = {
      'oauth_enabled' => '1', 'oauth_client_id' => 'cid', 'oauth_client_secret' => secret,
      'oauth_authorize_url' => 'https://id.example.com/authorize', 'oauth_token_url' => 'https://id.example.com/token',
      'oauth_userinfo_url' => 'https://id.example.com/userinfo', 'oauth_expected_issuer' => 'https://id.example.com',
      'oauth_login_field' => 'preferred_username', 'oauth_bypass_twofa' => bypass
    }
  end

  after do
    user.destroy
    Setting.where(name: 'twofa').delete_all
    Setting.clear_cache
    Setting.twofa = @twofa_setting
  end

  def sso_login(back_url: nil)
    get '/oauth/sso/authorize', params: { back_url: back_url }.compact
    query = Rack::Utils.parse_nested_query(URI.parse(response.location).query)
    token = JWT.encode({ 'iss' => 'https://id.example.com', 'aud' => 'cid', 'sub' => user.login, 'nonce' => query['nonce'],
                         'exp' => Time.now.to_i + 300 }, secret, 'HS256')
    allow_any_instance_of(OauthController).to receive(:exchange_code_for_token).and_return('access_token' => 'at', 'id_token' => token)
    allow_any_instance_of(OauthController).to receive(:get_user_info).and_return('sub' => user.login, 'preferred_username' => user.login)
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

  context 'when the bypass is on' do
    let(:bypass) { '1' }

    it 'signs in without a code' do
      sso_login
      expect(response).to redirect_to('/my/page')
      expect(signed_in?).to be(true)
    end
  end
end
