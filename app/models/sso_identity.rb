# frozen_string_literal: true

# The identity at a provider that a Redmine user signs in with: one per user,
# and never shared by two users (both enforced by the database). It belongs to
# the provider with its issuer.
class SsoIdentity < ApplicationRecord
  belongs_to :user

  validates :issuer, :subject, presence: true, length: { maximum: 255 }

  class << self
    # The issuer and subject to store for the claims of a verified id_token. In
    # Entra ID `sub` differs per app registration; the tenant and `oid` (the id
    # of the user in Microsoft Graph) are the same for every application.
    def key_for(claims)
      issuer = issuer_for(claims['iss'])
      return { issuer: issuer, subject: claims['sub'].to_s } unless BlessThisRedmineSso::Connection.entra_tenant(claims['iss'])

      { issuer: issuer, subject: claims['oid'].to_s.downcase }
    end

    # One spelling for all the issuers of a tenant in Entra ID.
    def issuer_for(issuer)
      tenant = BlessThisRedmineSso::Connection.entra_tenant(issuer)
      tenant ? "https://login.microsoftonline.com/#{tenant.downcase}/v2.0" : issuer.to_s
    end

    def user_for(key)
      where(key).detect { |identity| identity.issuer == key[:issuer] && identity.subject == key[:subject] }&.user
    end

    # Links an account to the identity it signs in with; from then on the link
    # decides, not the login. False when the account has another identity.
    def link(user, key)
      transaction(requires_new: true) { create!(key.merge(user: user)) }
      Rails.logger.info "SSO #{user.admin? ? 'admin' : 'user'} linked: '#{user.login}' (id #{user.id}) " \
                        "to subject #{key[:subject].inspect} of #{key[:issuer]}"
      true
    rescue ActiveRecord::RecordNotUnique
      # Also ends up here when the same person signs in twice at the same time.
      user_for(key) == user
    end

    # Forgets the identities of a user, so the next SSO login links again.
    # Returns how many there were, or nil without such a user. With an issuer,
    # only the identity there.
    def unlink(login, issuer = nil)
      user = User.find_by_login(login)
      user && where({ user_id: user.id, issuer: issuer }.compact).delete_all
    end
  end
end
