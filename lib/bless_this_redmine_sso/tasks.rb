# frozen_string_literal: true

module BlessThisRedmineSso
  # What the rake tasks share: PROVIDER=<ID or name> says which provider a task
  # is about, the first one without it.
  module Tasks
    class << self
      # nil when there is none (yet).
      def find_provider
        wanted = ENV['PROVIDER'].to_s.strip
        return SsoProvider.sorted.first if wanted.empty?

        SsoProvider.find_by(id: wanted[/\A\d+\z/]) || SsoProvider.sorted.detect { |provider| provider.name.casecmp?(wanted) }
      end

      def provider
        find_provider || stop("#{missing}. Run: rake redmine:bless_this_sso:configure")
      end

      # The provider for the configure task, a new one when it does not exist.
      def provider_to_configure
        wanted = ENV['PROVIDER'].to_s.strip
        found = find_provider
        stop(missing) if found.nil? && wanted.match?(/\A\d+\z/)

        found || SsoProvider.new(name: wanted.presence)
      end

      # Which accounts are its own when OAUTH_AUTH_SOURCE_ID does not say it.
      def default_accounts(provider)
        return SsoProvider::ANY if SsoProvider.where.not(id: provider.id).none?

        provider.persisted? ? provider.accounts : SsoProvider::OWN
      end

      def update(provider, attributes)
        provider.update(attributes) || stop("#{provider.name} not saved: #{provider.errors.full_messages.join(', ')}")
      end

      # Changes settings that are the same for all providers; nil removes one.
      def update_settings(changes)
        Setting.clear_cache
        settings = (Setting.plugin_bless_this_redmine_sso.presence || {}).merge(changes).compact
        Setting.plugin_bless_this_redmine_sso = settings
        Setting.clear_cache
      end

      # Everything but its name, its accounts and its links.
      def reset(provider)
        kept = %w[id name accounts created_on updated_on]
        provider[:client_secret] = nil
        update(provider, SsoProvider.new.attributes.except('client_secret', *kept).merge('active' => false))
      end

      def print_provider(provider)
        state = ->(on) { on ? '✓ Enabled' : '❌ Disabled' }
        puts "Provider #{provider.id}: #{provider.name}"
        puts "  Active: #{state.call(provider.active?)}"
        puts "  Client (application) ID: #{provider.client_id}"
        puts "  Authorization URL: #{provider.authorize_url}"
        puts "  Token URL: #{provider.token_url}"
        puts "  User Info URL: #{provider.userinfo_url}"
        puts "  Scope: #{provider.scope}"
        puts "  Expected Issuer: #{provider.expected_issuer.presence || 'None'}"
        puts "  Expected Client ID (aud): #{provider.expected_client_id.presence || provider.client_id}"
        puts "  JWKS URL: #{provider.jwks_url.presence || 'None'}"
        puts "  Redirect URI: #{provider.redirect_uri.presence || 'Auto-generated'}"
        puts "  Logout URL: #{provider.logout_url.presence || 'None'}"
        puts "  Mapping Preset: #{provider.mapping_preset.presence || 'custom'}"
        puts "  Login Field(s): #{Connection.login_field(provider)}"
        puts "  Email Field(s): #{provider.email_field}"
        puts "  First Name Field(s): #{provider.firstname_field}"
        puts "  Last Name Field(s): #{provider.lastname_field}"
        names = UserCustomField.where(id: provider.custom_fields.keys).pluck(:id, :name).to_h
        provider.custom_fields.each { |id, keys| puts "  #{names[id.to_i] || "Custom field #{id}"}: #{keys}" }
        puts "  Accounts (authentication mode ID, any, internal or own): #{provider.accounts}"
        puts "  Auto-create Users: #{state.call(provider.auto_create?)}"
        puts "  Update Existing Users: #{state.call(provider.update_existing?)}"
        puts "  Match Users by Email: #{state.call(provider.match_by_email?)}"
        puts "  Case-insensitive Login Matching: #{state.call(provider.case_insensitive_login?)}"
        puts "  Bypass Redmine MFA: #{state.call(provider.bypass_twofa?)}"
        puts "  Use PKCE: #{state.call(provider.pkce?)}"
        puts "  Default Groups: #{provider.default_groups.presence || 'None'}"
        puts "  Linked Users: #{SsoIdentity.where(issuer: provider.identity_issuer).count}"
      end

      private

      def stop(message)
        warn "ERROR: #{message}"
        raise SystemExit, 1
      end

      def missing
        ENV['PROVIDER'].present? ? "no provider '#{ENV['PROVIDER']}'" : 'no provider configured'
      end
    end
  end
end
