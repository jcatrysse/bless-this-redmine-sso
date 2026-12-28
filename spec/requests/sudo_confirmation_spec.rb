# frozen_string_literal: true

require_relative '../rails_helper'
require 'jwt'
require 'securerandom'

# Core's sudo form, the button for users who sign in at the provider, and the
# way back, over the real routes and sessions; only the HTTP calls to the
# provider are replaced.
RSpec.describe 'Confirming sudo mode at the provider', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:secret) { 'client-secret-of-32-characters-xx' }
  let(:issuer) { 'https://id.example.com' }
  let(:settings) do
    {
      'oauth_enabled' => '1', 'oauth_client_id' => 'cid', 'oauth_client_secret' => secret,
      'oauth_provider_name' => 'Example ID',
      'oauth_authorize_url' => 'https://id.example.com/authorize', 'oauth_token_url' => 'https://id.example.com/token',
      'oauth_userinfo_url' => 'https://id.example.com/userinfo', 'oauth_expected_issuer' => issuer,
      'oauth_login_field' => 'preferred_username', 'oauth_pkce' => '1'
    }
  end
  let(:password) { 'Passw0rd!Passw0rd' }
  let(:user) { create_user }
  let(:new_mail) { "new.#{user.login}@example.net" }
  let(:new_time_zone) { 'Brussels' }
  let(:sudo_mode) { true }

  before do
    allow(Redmine::SudoMode).to receive(:enabled?).and_return(sudo_mode)
    Setting.plugin_bless_this_redmine_sso = settings
    SsoIdentity.link(user, issuer: issuer, subject: 'sub-1')
    post '/login', params: { username: user.login, password: password }
    # The sudo window that the login opened passes.
    travel 16.minutes
    @sudo_before = session[:sudo_timestamp]
  end

  after do
    travel_back
    created_users.each(&:destroy)
  end

  def created_users
    @created_users ||= []
  end

  def create_user
    user = User.new(firstname: 'Sudo', lastname: 'User', language: 'en')
    user.login = "sso_sudo_#{SecureRandom.hex(4)}"
    user.mail = "#{user.login}@example.net"
    user.password = user.password_confirmation = password
    user.save!
    created_users << user
    user
  end

  # Preferences, because other plugins can keep users from changing their own
  # name and address.
  def change_account(params = {})
    put '/my/account', params: { pref: { time_zone: new_time_zone, comments_sorting: 'desc' } }.merge(params)
  end

  def time_zone
    User.find(user.id).pref.time_zone
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def fields_of(form)
    form.css('input[name]').to_h { |input| [input['name'], input['value']] }
  end

  def press_button(sudo_action = nil)
    fields = sudo_action ? { sudo_action: sudo_action } : fields_of(page.at_css('#sso-sudo-form'))
    post '/oauth/sudo', params: fields
    @request_to_provider = Rack::Utils.parse_nested_query(URI.parse(response.location).query) if response.redirect?
  end

  # The provider sends the browser back; claims that are nil are left out.
  def come_back(claims: {}, key: secret, state: @request_to_provider['state'])
    payload = { 'iss' => issuer, 'aud' => 'cid', 'sub' => 'sub-1', 'nonce' => @request_to_provider['nonce'],
                'exp' => Time.now.to_i + 300, 'auth_time' => Time.now.to_i }.merge(claims).compact
    allow_any_instance_of(OauthController).to receive(:exchange_code_for_token)
      .and_return('access_token' => 'at', 'id_token' => JWT.encode(payload, key, 'HS256'))
    get '/oauth/callback', params: { state: state, code: 'code' }
  end

  def submit_action
    form = page.at_css('#sso-sudo-continue')
    fields = fields_of(form)
    method = fields.delete('_method') || form['method']
    process(method.downcase.to_sym, form['action'], params: Rack::Utils.parse_nested_query(fields.to_query))
  end

  def sudo_form?
    page.at_css('#sudo_password').present?
  end

  def expect_refusal(message)
    expect(page.at_css('#flash_error').text).to include(message)
    expect(page.css('script').text).not_to include('sso-sudo-continue')
    expect(session[:sudo_timestamp]).to eq(@sudo_before)
    submit_action
    expect(sudo_form?).to be(true)
    expect(time_zone).not_to eq(new_time_zone)
  end

  describe 'the button' do
    it 'is on the sudo form next to the password' do
      change_account
      expect(sudo_form?).to be(true)
      expect(page.at_css('#sudo-form input[name="pref[time_zone]"]')['value']).to eq(new_time_zone)
      expect(page.at_css('#sso-sudo-submit')['value']).to eq('Confirm with Example ID')
      expect(time_zone).not_to eq(new_time_zone)
    end

    it 'is in the dialog too' do
      post "/users/#{user.id}/email_addresses", params: { email_address: { address: new_mail } }, xhr: true
      expect(response.media_type).to eq('text/javascript')
      expect(response.body).to include('sudo_password').and include('sso-sudo-submit')
    end

    it 'sends what was filled in unreadable, because requests are logged' do
      change_account
      expect(page.at_css('#sso-sudo-form').to_html).not_to include(new_time_zone)
    end

    it 'is not there for a user without a linked identity' do
      SsoIdentity.unlink(user.login)
      change_account
      expect(sudo_form?).to be(true)
      expect(response.body).not_to include('sso-sudo')
      post '/oauth/sudo', params: { sudo_action: 'x' }
      expect(response).to have_http_status(:forbidden)
    end

    it 'is not there for an identity of another issuer' do
      Setting.plugin_bless_this_redmine_sso = settings.merge('oauth_expected_issuer' => 'https://other.example.com')
      change_account
      expect(response.body).not_to include('sso-sudo')
    end

    it 'is not there when the plugin is off or not configured' do
      [{ 'oauth_enabled' => '0' }, { 'oauth_token_url' => '' }].each do |change|
        Setting.plugin_bless_this_redmine_sso = settings.merge(change)
        change_account
        expect(sudo_form?).to be(true)
        expect(response.body).not_to include('sso-sudo')
      end
    end

    context 'with sudo mode off' do
      let(:sudo_mode) { false }

      it 'is not there, nor is the form' do
        change_account
        expect(response).to redirect_to('/my/account')
        expect(time_zone).to eq(new_time_zone)
        post '/oauth/sudo', params: { sudo_action: 'x' }
        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  describe 'a user whose authentication mode has no password' do
    let(:mode) { AuthSourceWithoutPassword.create!(name: "Mode #{SecureRandom.hex(4)}") }

    before do
      stub_const('AuthSourceWithoutPassword', Class.new(AuthSource) { def sso_only? = true })
      user.update_columns(auth_source_id: mode.id, hashed_password: '')
    end

    after do
      created_users.each(&:destroy)
      created_users.clear
      mode.destroy
    end

    it 'gets the button and no password field' do
      change_account
      expect(response).to have_http_status(:ok)
      expect(page.at_css('h2').text).to eq('Confirm to continue')
      expect(sudo_form?).to be(false)
      expect(page.at_css('#sso-sudo-submit')).to be_present
      expect(page.at_css('#sso-sudo-sign-in')).to be_nil
      expect(time_zone).not_to eq(new_time_zone)
    end

    it 'gets no password field in the dialog either' do
      post "/users/#{user.id}/email_addresses", params: { email_address: { address: new_mail } }, xhr: true
      expect(response.body).to include(".dialog('option', 'title', 'Confirm to continue').children('form, .nodata').remove();")
        .and include('sso-sudo-submit').and include('Sign in at Example ID again to confirm.')
    end

    it 'confirms at the provider' do
      change_account
      press_button
      come_back
      expect(session[:sudo_timestamp]).to be > @sudo_before
      submit_action
      expect(response).to redirect_to('/my/account')
      expect(time_zone).to eq(new_time_zone)
    end

    it 'cannot confirm with a password' do
      change_account(sudo_password: password)
      expect(session[:sudo_timestamp]).to eq(@sudo_before)
      expect(time_zone).not_to eq(new_time_zone)
    end

    it 'is told to sign in again when the provider cannot confirm' do
      SsoIdentity.unlink(user.login)
      change_account
      expect(sudo_form?).to be(false)
      expect(response.body).not_to include('sso-sudo-form')
      expect(page.at_css('#sso-sudo-sign-in').text).to include('has no password in Redmine')

      post "/users/#{user.id}/email_addresses", params: { email_address: { address: new_mail } }, xhr: true
      expect(response.body).to include('sso-sudo-sign-in')
      expect(response.body).not_to include('sso-sudo-form')
    end
  end

  it 'leaves the password field to a user of any other authentication mode' do
    mode = AuthSource.create!(name: "Mode #{SecureRandom.hex(4)}")
    user.update_columns(auth_source_id: mode.id)
    change_account
    expect(sudo_form?).to be(true)
    expect(page.at_css('#sso-sudo-submit')).to be_present
    user.update_columns(auth_source_id: nil)
    mode.destroy
  end

  it 'leaves the confirmation with the password as it is' do
    change_account(sudo_password: 'wrong')
    expect(sudo_form?).to be(true)
    expect(page.at_css('#sso-sudo-submit')).to be_present
    change_account(sudo_password: password)
    expect(time_zone).to eq(new_time_zone)
  end

  it 'asks the provider for a new sign-in, with nothing about the action in the address' do
    change_account
    press_button
    expect(response.location).to start_with('https://id.example.com/authorize?')
    expect(@request_to_provider).to include('prompt' => 'login', 'max_age' => '0', 'code_challenge_method' => 'S256')
    expect(@request_to_provider.keys).to match_array(
      %w[client_id redirect_uri scope response_type state nonce prompt max_age code_challenge code_challenge_method]
    )
    expect(CGI.unescape(response.location)).not_to include(new_time_zone)
    expect(session[:oauth_sudo].to_json).not_to include(new_time_zone)
  end

  it 'works without PKCE' do
    Setting.plugin_bless_this_redmine_sso = settings.merge('oauth_pkce' => '0')
    change_account
    press_button
    expect(@request_to_provider.keys.grep(/code_challenge/)).to be_empty
    come_back
    expect(session[:sudo_timestamp]).to be > @sudo_before
  end

  it 'starts sudo mode after the sign-in and submits the action again' do
    change_account
    press_button
    before = user.reload.attributes
    come_back
    expect(response).to have_http_status(:ok)
    expect(user.reload.attributes).to eq(before)
    expect(time_zone).not_to eq(new_time_zone)
    expect(session[:sudo_timestamp]).to be > @sudo_before
    expect(page.at_css('#sso-sudo-continue')['action']).to eq('/my/account')
    expect(fields_of(page.at_css('#sso-sudo-continue'))).to include('_method' => 'put', 'pref[time_zone]' => new_time_zone)

    submit_action
    expect(response).to redirect_to('/my/account')
    expect(User.find(user.id).pref).to have_attributes(time_zone: new_time_zone, comments_sorting: 'desc')
  end

  it 'sends the authenticity token along, also when each form has its own' do
    allow_any_instance_of(ApplicationController).to receive(:protect_against_forgery?).and_return(true)
    allow_any_instance_of(ApplicationController).to receive(:per_form_csrf_tokens).and_return(true)
    get '/my/account'
    change_account(authenticity_token: fields_of(page.at_css('#my_account_form'))['authenticity_token'])
    press_button
    come_back
    submit_action
    expect(response).to redirect_to('/my/account')
    expect(time_zone).to eq(new_time_zone)

    change_account
    expect(response).to have_http_status(422)
  end

  it 'opens a page that was asked for again, at its own address' do
    user.update_columns(admin: true)
    get '/settings', params: { tab: 'users' }
    press_button
    come_back
    form = page.at_css('#sso-sudo-continue')
    expect([form['method'], form['action'], fields_of(form)]).to eq(['get', '/settings', { 'tab' => 'users' }])
    submit_action
    expect(response).to have_http_status(:ok)
    expect(page.at_css('#tab-content-users')).to be_present
    user.update_columns(admin: false)
  end

  it 'gives the answer as a page when the action came from a dialog' do
    post "/users/#{user.id}/email_addresses.js", params: { email_address: { address: new_mail } }, xhr: true
    sudo_action = response.body[/name=\\"sudo_action\\" value=\\"([^"\\]+)/, 1]
    press_button(sudo_action)
    come_back
    submit_action
    expect(response).to redirect_to("/users/#{user.id}/email_addresses")
    expect(user.reload.mails).to include(new_mail)
  end

  describe 'a refused sign-in' do
    before do
      change_account
      press_button
    end

    it 'of another user' do
      SsoIdentity.link(create_user, issuer: issuer, subject: 'sub-2')
      come_back(claims: { 'sub' => 'sub-2' })
      expect_refusal('not linked to this Redmine user')
    end

    it 'of somebody Redmine does not know' do
      come_back(claims: { 'sub' => 'sub-3' })
      expect_refusal('not linked to this Redmine user')
      expect(SsoIdentity.where(subject: 'sub-3')).to be_empty
    end

    it 'without auth_time' do
      come_back(claims: { 'auth_time' => nil })
      expect_refusal('does not say when you signed in')
    end

    it 'with an auth_time that is not a time' do
      come_back(claims: { 'auth_time' => Time.now.to_i.to_s })
      expect_refusal('does not say when you signed in')
    end

    it 'from too long ago' do
      come_back(claims: { 'auth_time' => Time.now.to_i - 301 })
      expect_refusal('too long ago')
    end

    it 'from the future' do
      come_back(claims: { 'auth_time' => Time.now.to_i + 120 })
      expect_refusal('too long ago')
    end

    it 'with another nonce' do
      come_back(claims: { 'nonce' => 'another' })
      expect_refusal('nonce')
    end

    it 'with another signature' do
      come_back(key: 'another-secret-of-32-characters-xx')
      expect_refusal('signature')
    end

    it 'for another application' do
      come_back(claims: { 'aud' => 'other' })
      expect_refusal('audience')
    end

    it 'of another issuer' do
      come_back(claims: { 'iss' => 'https://other.example.com' })
      expect_refusal('issuer')
    end

    it 'that the user cancelled at the provider' do
      get '/oauth/callback', params: { state: @request_to_provider['state'], error: '<b>access_denied</b>' }
      expect_refusal('<b>access_denied</b>')
    end

    it 'with another state' do
      come_back(state: 'another')
      expect(response).to redirect_to('/login')
      expect(session[:sudo_timestamp]).to eq(@sudo_before)
    end
  end

  it 'takes the tolerance from the settings' do
    Setting.plugin_bless_this_redmine_sso = settings.merge('oauth_sudo_max_age' => '10')
    change_account
    press_button
    come_back(claims: { 'auth_time' => Time.now.to_i - 590 })
    expect(session[:sudo_timestamp]).to be > @sudo_before
  end

  it 'uses 5 minutes when the tolerance is not usable' do
    expect([nil, '', '0', '-3', '61', 'x', '1', '60'].map do |value|
      BlessThisRedmineSso::SudoConfirmation.max_age('oauth_sudo_max_age' => value)
    end).to eq([5, 5, 5, 5, 5, 5, 1, 60])
  end

  it 'counts once' do
    change_account
    press_button
    come_back
    confirmed = session[:sudo_timestamp]
    travel 1.minute
    come_back
    expect(response).to redirect_to('/login')
    expect(session[:sudo_timestamp]).to eq(confirmed)
  end

  it 'is not taken for a login' do
    change_account
    press_button
    post '/logout'
    come_back
    expect(response).to redirect_to('/login')
    expect(session[:user_id]).to be_nil
  end

  it 'only takes an action that this user was asked to confirm' do
    change_account
    sudo_action = fields_of(page.at_css('#sso-sudo-form'))['sudo_action']
    other = create_user
    SsoIdentity.link(other, issuer: issuer, subject: 'sub-2')
    post '/logout'
    post '/login', params: { username: other.login, password: password }
    [sudo_action, 'x', nil].each do |value|
      post '/oauth/sudo', params: { sudo_action: value }
      expect(response).to have_http_status(422)
      expect(session[:oauth_sudo]).to be_nil
    end
  end

  it 'refuses an action that has waited too long' do
    change_account
    press_button
    travel 16.minutes
    come_back
    expect(response).to have_http_status(422)
    expect(session[:sudo_timestamp]).to eq(@sudo_before)
  end

  it 'says so when the action does not fit in the session' do
    change_account(big: SecureRandom.hex(40_000))
    press_button
    expect(response).to have_http_status(422)
    expect(response.body).to include('too large to confirm')
    expect(session[:oauth_sudo]).to be_nil
  end

  it 'counts what is in the session already' do
    big = { 'filters' => 'x' * 25_000 }
    allow_any_instance_of(OauthController).to receive(:require_login) { |controller| controller.session[:issue_query] = big }
    change_account(big: SecureRandom.hex(12_000))
    press_button
    expect(response).to have_http_status(422)

    change_account(big: SecureRandom.hex(5_000))
    press_button
    expect(response.location).to start_with('https://id.example.com/authorize?')
  end

  it 'does not overflow a cookie' do
    jar = ActionDispatch::Request.new(Rails.application.env_config.merge(Rack::MockRequest.env_for('/'))).cookie_jar
    largest = { 'x' => 'x' * (BlessThisRedmineSso::SudoConfirmation::COOKIE_LIMIT - 8) }
    expect { jar.encrypted['_redmine_session'] = { value: largest } }.not_to raise_error
    expect { jar.encrypted['_redmine_session'] = { value: { 'x' => 'x' * 2_600 } } }.to raise_error(ActionDispatch::Cookies::CookieOverflow)
  end

  it 'leaves room for the rest of the session in a cookie' do
    allow(Rails.application.config).to receive(:session_store).and_return(ActionDispatch::Session::CookieStore)
    change_account
    press_button
    expect(response.location).to start_with('https://id.example.com/authorize?')

    change_account(big: SecureRandom.hex(1_000))
    press_button
    expect(response).to have_http_status(422)
    expect(session[:oauth_sudo]).to be_nil
  end

  it 'asks to sign in first' do
    post '/logout'
    post '/oauth/sudo', params: { sudo_action: 'x' }
    expect(response).to redirect_to(%r{/login})
  end
end
