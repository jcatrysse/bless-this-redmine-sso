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

  after { created_users.each { |user| User.find_by(id: user.id)&.destroy } }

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

    it 'does not use the display name when it is among the configured fields' do
      settings['oauth_login_field'] = 'name,preferred_username'
      user = create_user
      other = create_user
      sso_login({ 'sub' => 's-1', 'name' => user.login, 'preferred_username' => other.login })
      expect(session[:user_id]).to eq(other.id)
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
end
