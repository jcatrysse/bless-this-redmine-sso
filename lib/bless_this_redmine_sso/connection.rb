# frozen_string_literal: true

module BlessThisRedmineSso
  # Reads the settings and the connection of a provider, for the controllers,
  # the pages and the rake tasks alike.
  module Connection
    # Keys with the name of a person: not unique, and users can often change it.
    # The settings page warns when one of them is a login field.
    NAME_KEYS = %w[name displayname display_name nickname given_name givenname first_name firstname
                   family_name familyname last_name lastname surname sn].freeze

    # What earlier versions filled in by themselves. Nobody chose the display
    # name that these start with, so it is left out.
    FORMER_LOGIN_FIELDS = %w[
      name,preferred_username,sub,login,userPrincipalName
      name,preferred_username,sub
    ].freeze

    # Key in config/configuration.yml that takes precedence over the stored
    # secret of the provider with ID 1. The others have _<ID> after it, so that
    # a secret never goes to another provider.
    CLIENT_SECRET_KEY = 'bless_this_sso_client_secret'

    REQUIRED = {
      client_id: :label_client_id,
      authorize_url: :label_authorize_url,
      token_url: :label_token_url,
      userinfo_url: :label_userinfo_url,
      expected_issuer: :label_expected_issuer
    }.freeze

    # The client secret and the tokens go to these, the keys come from them.
    TLS = {
      token_url: :label_token_url,
      userinfo_url: :label_userinfo_url,
      jwks_url: :label_jwks_url
    }.freeze

    # Issuers of Microsoft Entra ID (v2.0, the national clouds and v1.0); the
    # first path segment is the tenant.
    ENTRA_ISSUER = %r{\Ahttps://(?:login\.microsoftonline\.com|login\.microsoftonline\.us|login\.partner\.microsoftonline\.cn|sts\.windows\.net)/([^/]*)}i
    TENANT_ID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/

    class << self
      def enabled?
        on?('oauth_enabled')
      end

      def sso_only?
        enabled? && on?('oauth_sso_only')
      end

      # What keeps SSO logins from working safely, as translated messages.
      def problems(provider)
        missing = REQUIRED.reject { |name, _label| provider[name].present? }.values
        missing << :label_client_secret if client_secret(provider).blank?
        problems = missing.map { |label| Discovery.problem(:problem_setting_missing, setting: label) }
        issuer = provider.expected_issuer
        problems << Discovery.problem(:problem_issuer_tenant, setting: :label_expected_issuer) if issuer.present? && !valid_issuer?(issuer)
        insecure = TLS.select { |name, _label| provider[name].present? && !Discovery.secure_url?(provider[name]) }
        problems + insecure.map { |_name, label| Discovery.problem(:problem_insecure_url, setting: label) }
      end

      # The same for all providers together, while SSO is on.
      def all_problems
        return [] unless enabled?

        providers = SsoProvider.available.to_a
        return [Discovery.problem(:text_no_provider)] if providers.empty?

        providers.flat_map { |provider| provider.problems.map { |problem| "#{provider.name}: #{problem}" } }
      end

      def client_secret(provider)
        (configured_client_secret(provider) || provider.client_secret).to_s
      end

      # The client secret in config/configuration.yml, nil when it is not there.
      def configured_client_secret(provider)
        Redmine::Configuration[client_secret_key(provider)].presence if provider.persisted?
      end

      def client_secret_key(provider)
        provider.id == 1 ? CLIENT_SECRET_KEY : "#{CLIENT_SECRET_KEY}_#{provider.id}"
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

      def login_field(provider)
        value = provider.login_field.to_s
        former = value.delete(' ')
        FORMER_LOGIN_FIELDS.include?(former) ? former.delete_prefix('name,') : value
      end

      # The user info keys that may hold the login, in the configured order.
      def login_keys(provider)
        login_field(provider).split(',').map(&:strip).reject(&:blank?)
      end

      def name_as_login?(provider)
        login_keys(provider).any? { |key| NAME_KEYS.include?(key.downcase) }
      end

      private

      def on?(name)
        %w[1 true].include?(Setting.plugin_bless_this_redmine_sso[name].to_s.downcase)
      end
    end
  end
end
