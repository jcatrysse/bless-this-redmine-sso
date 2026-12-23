module BlessThisRedmineSso
  module Patches
    # A user who signs in through SSO keeps their password at the provider, so
    # Redmine offers no local password management for them: no "Change
    # password", no /my/password, no lost-password mail (Jan, 2026-10-07).
    # Core uses the same switch for LDAP users. The mark lives in the user's
    # preferences: no custom field, no schema change. Admins can still set a
    # password in Administration > Users, and turning SSO off lifts the block.
    module UserPatch
      SSO_USER_PREF = :bless_this_sso_user

      def self.prepended(base)
        base.has_many :sso_identities, dependent: :delete_all
      end

      def change_password_allowed?
        return false if bless_this_sso_user?

        super
      end

      def bless_this_sso_user?
        settings = Setting.plugin_bless_this_redmine_sso || {}
        return false unless %w[1 true].include?(settings['oauth_enabled'].to_s.downcase)

        preference.present? && preference[SSO_USER_PREF].to_s == '1'
      end

      def mark_as_bless_this_sso_user!
        return if pref[SSO_USER_PREF].to_s == '1'

        pref[SSO_USER_PREF] = '1'
        pref.save
      end

      # Takes over what the provider says about the user; blank values change
      # nothing. The errors are on the user when it returns false.
      def update_from_sso(profile)
        updated = false
        # The login is intentionally left untouched to preserve the existing
        # Redmine username even if the OAuth provider uses different casing.
        { firstname: profile[:firstname], lastname: profile[:lastname] }.each do |name, value|
          next if value.blank? || self[name] == value

          self[name] = value
          updated = true
        end
        if profile[:mail].present? && !mail.casecmp?(profile[:mail])
          if email_address
            email_address.update(address: profile[:mail])
          else
            build_email_address(address: profile[:mail])
          end
          updated = true
        end
        (profile[:custom_fields] || {}).each do |cf_id, value|
          next if custom_field_value(cf_id).to_s == value.to_s

          self.custom_field_values = { cf_id => value }
          updated = true
        end
        return true if !updated || save

        Rails.logger.error "Failed to update user: #{errors.full_messages.join(', ')}"
        false
      end
    end
  end
end

User.prepend(BlessThisRedmineSso::Patches::UserPatch) unless User < BlessThisRedmineSso::Patches::UserPatch
