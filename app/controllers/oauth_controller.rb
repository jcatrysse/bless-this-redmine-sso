require 'json'
require 'securerandom'
require 'uri'
require 'base64'
require 'digest'
require 'jwt'
require 'openssl'

class OauthController < ApplicationController
  class IdTokenValidationError < StandardError; end
  class InsecureUrlError < StandardError; end
  # Allow OAuth endpoints to be accessed without prior Redmine login
  skip_before_action :check_if_login_required, only: %i[authorize callback], raise: false
  before_action :require_admin, only: :discover if respond_to?(:before_action)
  after_action :flag_refused_login, only: [:authorize, :callback]
  
  def authorize
    # Redirect to OAuth authorization endpoint
    settings = Setting.plugin_bless_this_redmine_sso

    session.delete(:oauth_back_url)
    if (back_url = params[:back_url]).present?
      if (validated_back_url = validate_back_url(back_url))
        session[:oauth_back_url] = validated_back_url
      end
    end

    unless oauth_configured?
      flash[:error] = l(:flash_oauth_not_configured, scope: :bless_this_redmine_sso)
      redirect_to signin_path
      return
    end
    
    client_id = settings['oauth_client_id']
    redirect_uri = settings['oauth_redirect_uri'].presence || "#{request.base_url}/oauth/callback"
    scope = settings['oauth_scope']
    authorize_url = settings['oauth_authorize_url']
    
    # Generate state parameter for security
    state = SecureRandom.hex(16)
    session[:oauth_state] = state
    nonce = SecureRandom.hex(16)
    session[:oauth_nonce] = nonce

    pkce_enabled = %w[1 true].include?(settings['oauth_pkce'].to_s.downcase)
    if pkce_enabled
      code_verifier = SecureRandom.urlsafe_base64(32)
      session[:oauth_code_verifier] = code_verifier
      code_challenge = Base64.urlsafe_encode64(Digest::SHA256.digest(code_verifier)).delete('=')
    end

    params = {
      client_id: client_id,
      redirect_uri: redirect_uri,
      scope: scope,
      response_type: 'code',
      state: state,
      nonce: nonce
    }

    if pkce_enabled
      params[:code_challenge] = code_challenge
      params[:code_challenge_method] = 'S256'
    end

    auth_url = "#{authorize_url}?#{URI.encode_www_form(params)}"

    redirect_to auth_url
  end

  def discover
    result = BlessThisRedmineSso::Discovery.discover(
      provider: params[:provider],
      discovery_url: params[:discovery_url],
      tenant: params[:tenant] || params[:microsoft_tenant],
      base_url: params[:base_url],
      casdoor_base_url: params[:casdoor_base_url]
    )

    render json: {
      success: true,
      settings: result[:settings],
      warnings: result[:warnings],
      discovery_url: result[:discovery_url]
    }
  rescue BlessThisRedmineSso::Discovery::Error => e
    render json: { success: false, error: e.message }, status: :unprocessable_entity
  end
  
  def callback
    # Handle callback from OAuth provider
    settings = Setting.plugin_bless_this_redmine_sso
    code = params[:code]
    state = params[:state]
    
    # Verify state parameter
    unless state.present? && state == session[:oauth_state]
      flash[:error] = l(:flash_invalid_state, scope: :bless_this_redmine_sso)
      redirect_to signin_path
      return
    end
    
    session.delete(:oauth_state)
    
    if code.present?
      begin
        # Exchange code for access token
        token_response = exchange_code_for_token(code)
        
        if token_response && token_response['access_token']
          begin
            claims = verify_id_token(token_response['id_token'])
          rescue IdTokenValidationError => e
            session.delete(:oauth_id_token)
            Rails.logger.error "ID token validation failed: #{e.message}"
            flash[:error] = l(:flash_invalid_id_token, scope: :bless_this_redmine_sso, error: ERB::Util.h(e.message))
            redirect_to signin_path
            return
          end

          # Get user info from OAuth provider
          user_info = get_user_info(token_response['access_token'])
          
          if user_info
            Rails.logger.info "OAuth user info received for subject #{user_info['sub'].inspect}"
            # Find or create user in Redmine
            user = same_subject?(claims, user_info) ? find_or_create_user(user_info, claims) : :identity_mismatch
            if user == :user_not_found
              flash[:error] = l(:flash_authentication_failed, scope: :bless_this_redmine_sso)
              redirect_to signin_path
            elsif user == :identity_mismatch
              flash[:error] = l(:flash_identity_mismatch, scope: :bless_this_redmine_sso)
              redirect_to signin_path
            elsif user == :identity_conflict
              flash[:error] = l(:flash_identity_conflict, scope: :bless_this_redmine_sso)
              redirect_to signin_path
            elsif user == :login_field_missing
              flash[:error] = l(:flash_login_field_missing, scope: :bless_this_redmine_sso,
                                fields: ERB::Util.h(BlessThisRedmineSso::Connection.login_field(settings)))
              redirect_to signin_path
            elsif user&.errors&.any?
              flash[:error] = ERB::Util.h(user.errors.full_messages.join(', '))
              redirect_to signin_path
            elsif user&.active?
              # Log the user in
              user.last_login_on = Time.now
              user.save!
              back_url = session.delete(:oauth_back_url)
              redirect_target = back_url && validate_back_url(back_url)
              bypass_twofa = %w[1 true].include?(settings['oauth_bypass_twofa'].to_s.downcase)
              if !bypass_twofa && user.twofa_active?
                user.mark_as_bless_this_sso_user!
                start_twofa_confirmation(user, redirect_target)
                return
              end
              self.logged_user = user
              # The provider login counts as re-authentication, like a
              # password login in core: start sudo mode (Jan, 2026-10-07).
              update_sudo_timestamp!
              # The password of an SSO user lives at the provider: no local
              # password management for this account from now on.
              user.mark_as_bless_this_sso_user! if user.is_a?(User)
              session[:oauth_logged_in] = true
              session.delete(:must_activate_twofa) if bypass_twofa
              Rails.logger.info "Successful OAuth authentication for '#{user.login}' from #{request.remote_ip}"
              redirect_to(redirect_target || my_page_path)
            else
              flash[:error] = l(:flash_user_inactive, scope: :bless_this_redmine_sso)
              redirect_to signin_path
            end
          else
            flash[:error] = l(:flash_user_info_failed, scope: :bless_this_redmine_sso)
            redirect_to signin_path
          end
        else
          flash[:error] = l(:flash_exchange_code_failed, scope: :bless_this_redmine_sso)
          redirect_to signin_path
        end
      rescue => e
        Rails.logger.error "OAuth callback error: #{e.message}"
        Rails.logger.error e.backtrace.join("\n")
        flash[:error] = l(:flash_authentication_failed, scope: :bless_this_redmine_sso)
        redirect_to signin_path
      end
    else
      # Core renders flash messages as HTML, so text from the provider, the
      # token or the user record is escaped before it goes into one.
      error_msg = params[:error] || l(:flash_unknown_error, scope: :bless_this_redmine_sso)
      flash[:error] = l(:flash_oauth_failed, scope: :bless_this_redmine_sso, error: ERB::Util.h(error_msg))
      redirect_to signin_path
    end
  end

  private

  # In SSO-only mode the login page sends the browser straight back to the
  # provider; this makes it stop there and show why the login was refused.
  def flag_refused_login
    flash[:oauth_refused] = true if flash[:error].present?
  end

  # Hands over to core's second step (AccountController#twofa), which asks for
  # the code and only then signs the user in. Same session as core prepares
  # after a password (AccountController#setup_twofa_session).
  def start_twofa_confirmation(user, back_url)
    session.delete(:oauth_id_token)
    session[:twofa_session_token] = Token.create(user: user, action: 'twofa_session').value
    session[:twofa_tries_counter] = 1
    session[:twofa_back_url] = back_url
    session[:twofa_autologin] = nil
    twofa = Redmine::Twofa.for_user(user)
    flash[:notice] = l('twofa_code_sent') if twofa.send_code(controller: 'account', action: 'twofa')
    redirect_to account_twofa_confirm_path
  end

  def oauth_configured?
    settings = Setting.plugin_bless_this_redmine_sso
    return false unless %w[1 true].include?(settings['oauth_enabled'].to_s.downcase)

    BlessThisRedmineSso::Connection.problems(settings).empty?
  end

  def secure_uri(url)
    raise InsecureUrlError, "#{url} is not an https:// address" unless BlessThisRedmineSso::Discovery.secure_url?(url)

    URI(url.strip)
  end

  def exchange_code_for_token(code)
    require 'net/http'
    require 'uri'
    require 'json'

    settings = Setting.plugin_bless_this_redmine_sso
    uri = secure_uri(settings['oauth_token_url'])

    redirect_uri = settings['oauth_redirect_uri'].presence || "#{request.base_url}/oauth/callback"

    session.delete(:oauth_id_token)

    params = {
      'grant_type' => 'authorization_code',
      'client_id' => settings['oauth_client_id'],
      'client_secret' => BlessThisRedmineSso::Connection.client_secret(settings),
      'code' => code,
      'redirect_uri' => redirect_uri
    }

    pkce_enabled = %w[1 true].include?(settings['oauth_pkce'].to_s.downcase)
    code_verifier = session.delete(:oauth_code_verifier)
    params['code_verifier'] = code_verifier if pkce_enabled && code_verifier

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = (uri.scheme == 'https')
    http.open_timeout = 5
    http.read_timeout = 5

    request = Net::HTTP::Post.new(uri)
    request.set_form_data(params)
    request['Accept'] = 'application/json'
    begin
      response = http.request(request)

      if response.code == '200'
        data = JSON.parse(response.body)
        session[:oauth_id_token] = data['id_token'] if data['id_token'].present?
        data
      else
        Rails.logger.error "Token exchange failed: #{response.body}"
        nil
      end
    rescue Net::OpenTimeout, Net::ReadTimeout => e
      Rails.logger.error "Token exchange timeout: #{e.message}"
      nil
    rescue StandardError => e
      Rails.logger.error "Token exchange error: #{e.message}"
      nil
    end
  end

  def verify_id_token(id_token)
    settings = Setting.plugin_bless_this_redmine_sso

    raise IdTokenValidationError, l(:error_id_token_missing, scope: :bless_this_redmine_sso) if id_token.blank?

    expected_issuer = settings['oauth_expected_issuer']
    unless BlessThisRedmineSso::Connection.valid_issuer?(expected_issuer)
      raise IdTokenValidationError, l(:error_id_token_invalid_issuer, scope: :bless_this_redmine_sso)
    end

    expected_audience = settings['oauth_expected_client_id'].presence || settings['oauth_client_id'].presence

    begin
      header = JWT.decode(id_token, nil, false).last || {}
    rescue JWT::DecodeError => e
      raise IdTokenValidationError, e.message
    end

    algorithm = header['alg'].to_s
    raise IdTokenValidationError, l(:error_id_token_missing_algorithm, scope: :bless_this_redmine_sso) if algorithm.blank?

    options = {
      verify_aud: expected_audience.present?,
      verify_iss: true,
      iss: expected_issuer,
      verify_expiration: true,
      verify_iat: false
    }
    options[:aud] = expected_audience if expected_audience.present?

    case algorithm
    when 'HS256', 'HS384', 'HS512'
      # A provider that publishes keys signs with those, not with the secret.
      if settings['oauth_jwks_url'].present?
        raise IdTokenValidationError, l(:error_id_token_unsupported_algorithm, scope: :bless_this_redmine_sso, algorithm: algorithm)
      end

      secret = BlessThisRedmineSso::Connection.client_secret(settings)
      if secret.blank?
        raise IdTokenValidationError, l(:error_id_token_missing_secret, scope: :bless_this_redmine_sso)
      end
      payload, = JWT.decode(id_token, secret, true, options.merge(algorithm: algorithm))
      check_claims(payload)
    when 'RS256'
      jwks_url = settings['oauth_jwks_url'].to_s
      if jwks_url.blank?
        raise IdTokenValidationError, l(:error_id_token_missing_jwks_url, scope: :bless_this_redmine_sso)
      end

      kid = header['kid'].to_s
      if kid.blank?
        raise IdTokenValidationError, l(:error_id_token_missing_kid, scope: :bless_this_redmine_sso)
      end

      jwk = fetch_jwk_for_kid(jwks_url, kid)
      payload, = JWT.decode(id_token, jwk.public_key, true, options.merge(algorithm: 'RS256'))
      check_claims(payload)
    else
      raise IdTokenValidationError, l(:error_id_token_unsupported_algorithm, scope: :bless_this_redmine_sso, algorithm: algorithm)
    end
  rescue JWT::InvalidIssuerError
    raise IdTokenValidationError, l(:error_id_token_invalid_issuer, scope: :bless_this_redmine_sso)
  rescue JWT::InvalidAudError
    raise IdTokenValidationError, l(:error_id_token_invalid_audience, scope: :bless_this_redmine_sso)
  rescue JWT::ExpiredSignature
    raise IdTokenValidationError, l(:error_id_token_expired, scope: :bless_this_redmine_sso)
  rescue JWT::VerificationError
    raise IdTokenValidationError, l(:error_id_token_signature, scope: :bless_this_redmine_sso)
  rescue JWT::DecodeError => e
    raise IdTokenValidationError, e.message
  end

  # The checks that JWT.decode does not do itself; returns the claims.
  def check_claims(claims)
    nonce = session.delete(:oauth_nonce)
    unless nonce.present? && claims['nonce'] == nonce
      raise IdTokenValidationError, l(:error_id_token_invalid_nonce, scope: :bless_this_redmine_sso)
    end

    required = %w[exp sub]
    required.push('tid', 'oid') if (tenant = BlessThisRedmineSso::Connection.entra_tenant(claims['iss']))
    if (missing = required.find { |claim| claims[claim].blank? })
      raise IdTokenValidationError, l(:error_id_token_missing_claim, scope: :bless_this_redmine_sso, claim: missing)
    end

    if tenant && !claims['tid'].to_s.casecmp?(tenant)
      raise IdTokenValidationError, l(:error_id_token_invalid_tenant, scope: :bless_this_redmine_sso)
    end

    claims
  end

  def fetch_jwk_for_kid(jwks_url, kid)
    jwks = load_jwks_keys(jwks_url)
    jwk_hash = jwks.find do |key|
      next unless key.is_a?(Hash)

      candidate = key['kid']
      candidate = key[:kid] if candidate.nil?
      candidate.to_s == kid
    end
    unless jwk_hash
      raise IdTokenValidationError, l(:error_id_token_jwk_not_found, scope: :bless_this_redmine_sso, kid: kid)
    end

    begin
      normalized_jwk = jwk_hash.each_with_object({}) do |(key, value), hash|
        hash[key.to_s] = value
      end

      JWT::JWK.import(normalized_jwk)
    rescue StandardError => e
      raise IdTokenValidationError, l(:error_id_token_jwk_import, scope: :bless_this_redmine_sso, error: e.message)
    end
  end

  def load_jwks_keys(jwks_url)
    @jwks_cache ||= {}
    return @jwks_cache[jwks_url] if @jwks_cache.key?(jwks_url)

    require 'net/http'
    require 'uri'
    require 'json'

    uri = secure_uri(jwks_url)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = (uri.scheme == 'https')
    http.open_timeout = 5
    http.read_timeout = 5

    request = Net::HTTP::Get.new(uri)
    request['Accept'] = 'application/json'
    response = http.request(request)

    unless response.is_a?(Net::HTTPSuccess)
      error = "#{response.code} #{response.message}".strip
      raise IdTokenValidationError, l(:error_id_token_jwks_fetch, scope: :bless_this_redmine_sso, error: error)
    end

    begin
      data = JSON.parse(response.body)
    rescue JSON::ParserError => e
      raise IdTokenValidationError, l(:error_id_token_jwks_invalid_json, scope: :bless_this_redmine_sso, error: e.message)
    end

    keys = data['keys']
    unless keys.is_a?(Array) && keys.any?
      raise IdTokenValidationError, l(:error_id_token_jwks_missing_keys, scope: :bless_this_redmine_sso)
    end

    @jwks_cache[jwks_url] = keys
  rescue IdTokenValidationError
    raise
  rescue StandardError => e
    raise IdTokenValidationError, l(:error_id_token_jwks_fetch, scope: :bless_this_redmine_sso, error: e.message)
  end

  def get_user_info(access_token)
    require 'net/http'
    require 'uri'
    require 'json'

    settings = Setting.plugin_bless_this_redmine_sso
    uri = secure_uri(settings['oauth_userinfo_url'])
    
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = (uri.scheme == 'https')
    http.open_timeout = 5
    http.read_timeout = 5

    request = Net::HTTP::Get.new(uri)
    request['Authorization'] = "Bearer #{access_token}"
    request['Accept'] = 'application/json'
    begin
      response = http.request(request)

      if response.code == '200'
        JSON.parse(response.body)
      else
        Rails.logger.error "Get user info failed: #{response.body}"
        nil
      end
    rescue Net::OpenTimeout, Net::ReadTimeout => e
      Rails.logger.error "Get user info timeout: #{e.message}"
      nil
    rescue StandardError => e
      Rails.logger.error "Get user info error: #{e.message}"
      nil
    end
  end

  def find_or_create_user(user_info, claims)
    # Extract user data from OAuth response using configurable mappings
    settings = Setting.plugin_bless_this_redmine_sso

    login_keys = BlessThisRedmineSso::Connection.login_keys(settings)
    email_keys = settings['oauth_email_field'].to_s.split(',').map(&:strip)
    firstname_keys = settings['oauth_firstname_field'].to_s.split(',').map(&:strip)
    lastname_keys = settings['oauth_lastname_field'].to_s.split(',').map(&:strip)

    resolved_custom_fields = {}
    if defined?(UserCustomField)
      UserCustomField.all.each do |cf|
        key_setting = settings["oauth_custom_field_#{cf.id}"]
        next if key_setting.blank?
        key_list = key_setting.to_s.split(',').map(&:strip)
        value = key_list.map { |key| user_info[key] }.find(&:present?)
        next if value.blank?
        resolved_custom_fields[cf.id.to_s] = value
      end
    end

    identity = SsoIdentity.key_for(claims)
    user = SsoIdentity.user_for(identity)
    linked = user.present?

    username = login_keys.map { |key| user_info[key] }.find(&:present?)
    return :login_field_missing if username.blank? && !linked

    email = email_keys.map { |key| user_info[key] }.find(&:present?) ||
            user_info['email']
    email = email.to_s.downcase if email.present?
    first_name = firstname_keys.map { |key| user_info[key] }.find(&:present?) ||
                 user_info['given_name'] || user_info['firstName'] || user_info['first_name'] || ''
    last_name = lastname_keys.map { |key| user_info[key] }.find(&:present?) ||
                user_info['family_name'] || user_info['lastName'] || user_info['last_name'] || ''

    user ||= match_user(settings, username, user_info)
    return user if user && !user.active?

    unless user
      auto_create = %w[1 true].include?(settings['oauth_auto_create'].to_s.downcase)
      return :user_not_found unless auto_create

      user = User.new(
        login: username,
        firstname: first_name,
        lastname: last_name,
        status: User::STATUS_ACTIVE,
        language: Setting.default_language,
        mail_notification: Setting.default_notification_option
      )
      user.build_email_address(address: email) if email.present?
      user.sso_identities.build(identity)

      # Set a random password (user will use OAuth). Prefer Redmine's own
      # generator when available so it respects configured password policies,
      # otherwise fall back to our local implementation.
      if user.respond_to?(:random_password)
        user.random_password
      else
        password = generate_random_password
        user.password = password
        user.password_confirmation = password
      end

      user.custom_field_values = resolved_custom_fields if resolved_custom_fields.any?

      if user.save
        Rails.logger.info "Created new user via OAuth: #{username}"
        settings['oauth_default_groups'].to_s.split(',').map(&:strip).reject(&:blank?).each do |gid|
          begin
            group = Group.find(gid)
            user.groups << group unless user.groups.include?(group)
          rescue ActiveRecord::RecordNotFound
            Rails.logger.warn "Default group not found: #{gid}"
          end
        end
        unless user.save
          Rails.logger.error "Failed to update user groups: #{user.errors.full_messages.join(', ')}"
          return user
        end
      else
        Rails.logger.error "Failed to create user: #{user.errors.full_messages.join(', ')}"
        return user
      end
    else
      return :identity_conflict unless linked || link_identity(user, identity)

      # Update user info from OAuth if needed
      update_existing = %w[1 true].include?(settings['oauth_update_existing'].to_s.downcase)
      updated = false
      if update_existing
        # The login is intentionally left untouched to preserve the existing
        # Redmine username even if the OAuth provider uses different casing.
        if user.firstname != first_name && first_name.present?
          user.firstname = first_name
          updated = true
        end
        if user.lastname != last_name && last_name.present?
          user.lastname = last_name
          updated = true
        end
        if email.present? && !user.mail.casecmp?(email)
          if user.email_address
            user.email_address.update(address: email)
          else
            user.build_email_address(address: email)
          end
          updated = true
        end

        resolved_custom_fields.each do |cf_id, value|
          if user.custom_field_value(cf_id).to_s != value.to_s
            user.custom_field_values = { cf_id => value }
            updated = true
          end
        end
      end

      if updated && !user.save
        Rails.logger.error "Failed to update user: #{user.errors.full_messages.join(', ')}"
        return user
      end
    end

    user
  end

  # The account for an identity that is not linked yet.
  def match_user(settings, username, user_info)
    # Find existing user by login. Optionally allow email-based association
    # when explicitly enabled in settings.
    match_by_email = %w[1 true].include?(settings['oauth_match_by_email'].to_s.downcase)

    case_insensitive = if settings.key?('oauth_case_insensitive_login')
                         %w[1 true yes on].include?(settings['oauth_case_insensitive_login'].to_s.downcase)
                       else
                         true
                       end

    username_downcase = username.to_s.downcase
    user = if case_insensitive
             # MySQL/MariaDB also ignore accents, so compare again in Ruby.
             match = User.find_by('LOWER(login) = ?', username_downcase)
             match if match && match.login.downcase == username_downcase
           else
             # MySQL/MariaDB compare with a case-insensitive collation, so
             # check the casing in Ruby, as core User.find_by_login does.
             User.where(login: username).detect { |u| u.login == username }
           end
    # Only the address in the email claim is covered by email_verified.
    if user.nil? && match_by_email && user_info['email'].present? && user_info['email_verified'].to_s == 'true'
      match = User.find_by_mail(user_info['email'])
      user = match if match && match.mails.any? { |mail| mail.casecmp?(user_info['email']) }
    end

    user
  end

  # Links an account to the identity it signs in with; from then on the link
  # decides, not the login. False when the account has another identity.
  def link_identity(user, identity)
    SsoIdentity.transaction(requires_new: true) { SsoIdentity.create!(identity.merge(user: user)) }
    Rails.logger.info "SSO #{user.admin? ? 'admin' : 'user'} linked: '#{user.login}' (id #{user.id}) " \
                      "to subject #{identity[:subject].inspect} of #{identity[:issuer]}"
    true
  rescue ActiveRecord::RecordNotUnique
    # Also ends up here when the same person signs in twice at the same time.
    SsoIdentity.user_for(identity) == user
  end

  # The user info only counts when it is about the subject of the id_token
  # (OpenID Connect Core 5.3.2). Microsoft Graph and Google v2 call it id.
  def same_subject?(claims, user_info)
    return user_info['sub'].to_s == claims['sub'].to_s if user_info['sub'].present?

    user_info['id'].present? && [claims['oid'], claims['sub']].compact.map(&:to_s).include?(user_info['id'].to_s)
  end

  # Fallback random password generator mimicking Redmine 6's implementation.
  # Users authenticated via OAuth won't need this password, but it must pass
  # Redmine's validation rules.
  def generate_random_password(length = 40)
    chars_list = [('A'..'Z').to_a, ('a'..'z').to_a, ('0'..'9').to_a]

    special_required = !defined?(Setting) ||
      (Setting.respond_to?(:password_required_char_classes) &&
       Setting.password_required_char_classes.include?('special_chars'))

    if special_required
      specials = if defined?(Setting) && Setting.const_defined?(:PASSWORD_CHAR_CLASSES)
                   ("\x20".."\x7e").to_a.select do |c|
                     c =~ Setting::PASSWORD_CHAR_CLASSES['special_chars']
                   end
                 else
                   %w[! @ # $ % ^ & *]
                 end
      chars_list << specials
    end

    chars_list.each {|v| v.reject! {|c| %(0O1l|'"`*).include?(c)}}

    password = +''
    chars_list.each do |chars|
      password << chars[SecureRandom.random_number(chars.size)]
      length -= 1
    end
    chars = chars_list.flatten
    length.times {password << chars[SecureRandom.random_number(chars.size)]}
    password.chars.shuffle(random: SecureRandom).join
  end
end
