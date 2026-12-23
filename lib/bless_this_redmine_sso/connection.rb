# frozen_string_literal: true

module BlessThisRedmineSso
  # Reads the connection settings, for the controller, the settings page and
  # the rake tasks alike.
  module Connection
    # `name` is a display name in OpenID Connect: users can often change it and
    # it is not unique, so it never identifies a login, whatever is configured.
    REFUSED_LOGIN_KEYS = %w[name].freeze

    # Key in config/configuration.yml that takes precedence over the setting.
    CLIENT_SECRET_KEY = 'bless_this_sso_client_secret'

    REQUIRED_SETTINGS = {
      'oauth_client_id' => :label_client_id,
      'oauth_authorize_url' => :label_authorize_url,
      'oauth_token_url' => :label_token_url,
      'oauth_userinfo_url' => :label_userinfo_url,
      'oauth_expected_issuer' => :label_expected_issuer
    }.freeze

    # The client secret and the tokens go to these, the keys come from them.
    TLS_SETTINGS = {
      'oauth_token_url' => :label_token_url,
      'oauth_userinfo_url' => :label_userinfo_url,
      'oauth_jwks_url' => :label_jwks_url
    }.freeze

    # Issuers of Microsoft Entra ID (v2.0, the national clouds and v1.0); the
    # first path segment is the tenant.
    ENTRA_ISSUER = %r{\Ahttps://(?:login\.microsoftonline\.com|login\.microsoftonline\.us|login\.partner\.microsoftonline\.cn|sts\.windows\.net)/([^/]*)}i
    TENANT_ID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/

    class << self
      # What keeps SSO logins from working safely, as translated messages.
      def problems(settings)
        missing = REQUIRED_SETTINGS.reject { |key, _label| settings[key].present? }.values
        missing << :label_client_secret if client_secret(settings).blank?
        problems = missing.map { |label| problem(:problem_setting_missing, label) }
        issuer = settings['oauth_expected_issuer']
        problems << problem(:problem_issuer_tenant, :label_expected_issuer) if issuer.present? && !valid_issuer?(issuer)
        insecure = TLS_SETTINGS.select { |key, _label| settings[key].present? && !Discovery.secure_url?(settings[key]) }
        problems + insecure.map { |_key, label| problem(:problem_insecure_url, label) }
      end

      def client_secret(settings)
        (configured_client_secret || settings['oauth_client_secret']).to_s
      end

      # The client secret in config/configuration.yml, nil when it is not there.
      def configured_client_secret
        Redmine::Configuration[CLIENT_SECRET_KEY].presence
      end

      # Every tenant shares the keys of Entra ID, so its issuer has to name one
      # tenant, by the ID that Microsoft puts in the token.
      def valid_issuer?(issuer)
        return false if issuer.blank?

        tenant = entra_tenant(issuer)
        tenant.nil? || tenant.match?(TENANT_ID)
      end

      # The tenant in an Entra ID issuer, nil for any other provider.
      def entra_tenant(issuer)
        issuer.to_s[ENTRA_ISSUER, 1]
      end

      # The user info keys that may hold the login, in the configured order.
      def login_keys(settings)
        settings['oauth_login_field'].to_s.split(',').map(&:strip).reject(&:blank?) - REFUSED_LOGIN_KEYS
      end

      private

      def problem(key, label)
        scope = :bless_this_redmine_sso
        I18n.t(key, scope: scope, setting: I18n.t(label, scope: scope))
      end
    end
  end
end
