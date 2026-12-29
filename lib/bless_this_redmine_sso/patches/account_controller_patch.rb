require 'rack/utils'

module BlessThisRedmineSso
  module Patches
    module AccountControllerPatch
      def self.included(base)
        base.class_eval do
          prepend InstanceMethods
        end
      end

      module InstanceMethods
        def login
          # Check if SSO-only mode is enabled
          if BlessThisRedmineSso::Connection.sso_only?
            # With one provider, only after a refused login: the page then shows
            # why. With more, people choose here where to sign in.
            if request.get? && (flash[:oauth_refused] || SsoProvider.available.count != 1)
              render 'oauth/choose'
              return
            end

            # Redirect to OAuth authorization unless this is a callback
            unless request.path.include?('/oauth/')
              Rails.logger.info "SSO-only mode enabled, redirecting to OAuth provider"
              query_params = {}
              if (back_url = params[:back_url]).present?
                query_params[:back_url] = back_url
              end
              url = '/oauth/sso/authorize'
              if query_params.present?
                query_string = Rack::Utils.build_query(query_params)
                url = "#{url}?#{query_string}"
              end
              redirect_to url
              return
            end
          end
          
          # Call original login method
          super
        end

        # No logout override: signing out of Redmine ends only the Redmine
        # session (core, POST only). The provider session stays; the login
        # page offers a separate "SSO Logout" link to the provider's logout URL.

        private

        # A password login is not the end of an SSO login that was left at the code.
        def password_authentication
          session.delete(:oauth_pending)
          super
        end

        # After the two-factor code: what an SSO login changes on the account.
        def handle_active_user(user)
          pending = session.delete(:oauth_pending)&.with_indifferent_access
          return super unless pending && pending[:user_id] == user.id

          if !SsoProvider.available.exists?(id: pending[:provider_id])
            refuse_sso_login l(:flash_oauth_not_configured, scope: :bless_this_redmine_sso)
          elsif SsoIdentity.user_for(pending[:identity]) != user && !SsoIdentity.link(user, pending[:identity])
            refuse_sso_login l(:flash_identity_conflict, scope: :bless_this_redmine_sso)
          elsif !user.update_from_sso(pending[:profile])
            refuse_sso_login ERB::Util.h(user.errors.full_messages.join(', '))
          else
            user.update_last_login_on!
            user.mark_as_bless_this_sso_user!
            super
          end
        end

        def refuse_sso_login(message)
          flash[:error] = message
          flash[:oauth_refused] = true
          redirect_to signin_path
        end
      end
    end
  end
end

# Apply the patch
unless AccountController.included_modules.include?(BlessThisRedmineSso::Patches::AccountControllerPatch)
  AccountController.send(:include, BlessThisRedmineSso::Patches::AccountControllerPatch)
end
