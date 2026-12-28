# frozen_string_literal: true

module BlessThisRedmineSso
  # Confirms Redmine's sudo mode with a new sign-in at the provider, for users
  # who have no Redmine password. The action that asked for the confirmation
  # goes along encrypted, in the button and then in the session, and is
  # submitted again afterwards, as core's own form does with the password.
  module SudoConfirmation
    class Refused < StandardError; end

    DEFAULT_MAX_AGE = 5
    # How long the sudo form can stay open, and then the page of the provider.
    FORM_WAIT = 1.day
    PROVIDER_WAIT = 15.minutes
    # Seconds that the clock of the provider may be ahead.
    CLOCK_SKEW = 60

    # Bytes that the whole session may take as JSON. A cookie holds 4 KB, and
    # Rails overflows it from about 2,200 on; a row in the database holds 64 KB.
    COOKIE_LIMIT = 2_000
    LIMIT = 50_000

    module CompressedJson
      def self.dump(value)
        ActiveSupport::Gzip.compress(value.to_json)
      end

      def self.load(value)
        JSON.parse(ActiveSupport::Gzip.decompress(value))
      end
    end

    class << self
      def offered_to?(user)
        settings = Setting.plugin_bless_this_redmine_sso
        Redmine::SudoMode.possible? && %w[1 true].include?(settings['oauth_enabled'].to_s.downcase) &&
          Connection.problems(settings).empty? &&
          SsoIdentity.where(user_id: user.id).pluck(:issuer).include?(SsoIdentity.issuer_for(settings['oauth_expected_issuer']))
      end

      # Whether the password on core's form can ever be right: an authentication
      # mode of another plugin can say that its users only sign in through SSO.
      def password_accepted?(user)
        source = user.auth_source
        !(source.respond_to?(:sso_only?) && source.sso_only?)
      end

      # How long ago, in minutes, the sign-in at the provider may be.
      def max_age(settings)
        minutes = settings['oauth_sudo_max_age'].to_i
        minutes.between?(1, 60) ? minutes : DEFAULT_MAX_AGE
      end

      # The claims are those of a verified id_token.
      def check!(claims, user, settings)
        provider = settings['oauth_provider_name']
        refuse(:error_sudo_other_identity, provider: provider) unless SsoIdentity.user_for(SsoIdentity.key_for(claims)) == user

        signed_in_at = claims['auth_time']
        refuse(:error_sudo_no_auth_time, provider: provider) unless signed_in_at.is_a?(Numeric)

        age = Time.now.to_i - signed_in_at
        refuse(:error_sudo_old_sign_in, provider: provider) unless age.between?(-CLOCK_SKEW, max_age(settings).minutes.to_i)
      end

      # The action behind the sudo form, for the button. The answer will be a
      # page of its own, also when the action came from a dialog.
      def for_form(request, fields, user)
        fields = fields.except('format') if fields['format'] == 'js'
        seal({ 'path' => request.path.delete_suffix('.js'), 'method' => request.request_method,
               'fields' => fields, 'user_id' => user.id }, :form, FORM_WAIT)
      end

      # Keeps the same action in the session, once the button is used, with
      # what the answer of the provider is checked against.
      def start(session, sealed, user, check)
        session[:oauth_sudo] = check.merge(action: seal(open_sealed(sealed, :form, user), :session, PROVIDER_WAIT)).stringify_keys
        cookie = Rails.application.config.session_store == ActionDispatch::Session::CookieStore
        return if session.to_hash.to_json.bytesize <= (cookie ? COOKIE_LIMIT : LIMIT)

        session.delete(:oauth_sudo)
        refuse(:error_sudo_too_large)
      end

      def from_session(sealed, user)
        open_sealed(sealed, :session, user)
      end

      private

      def seal(action, purpose, expires_in)
        encryptor.encrypt_and_sign(action, purpose: purpose, expires_in: expires_in)
      end

      def open_sealed(sealed, purpose, user)
        action = encryptor.decrypt_and_verify(sealed.to_s, purpose: purpose)
        action && action['user_id'] == user.id ? action : refuse(:error_sudo_expired)
      rescue ActiveSupport::MessageEncryptor::InvalidMessage
        refuse(:error_sudo_expired)
      end

      def refuse(message, **)
        raise Refused, I18n.t(message, scope: :bless_this_redmine_sso, **)
      end

      def encryptor
        key = Rails.application.key_generator.generate_key('bless_this_redmine_sso sudo', ActiveSupport::MessageEncryptor.key_len('aes-256-gcm'))
        ActiveSupport::MessageEncryptor.new(key, cipher: 'aes-256-gcm', serializer: CompressedJson)
      end
    end
  end
end
