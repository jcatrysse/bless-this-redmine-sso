# frozen_string_literal: true

# A provider to sign in at, with its own app registration. The issuer tells
# which identities are its own, `accounts` which accounts it may link.
class SsoProvider < ApplicationRecord
  include Redmine::SafeAttributes
  include Redmine::Ciphering

  # Any account: only for a provider that is the only one. Internal: accounts
  # without an authentication mode. Own: only what the provider created.
  # Otherwise the ID of the one authentication mode.
  ANY = 'any'
  INTERNAL = 'internal'
  OWN = 'own'

  attribute :scope, :string, default: 'openid email profile User.Read'
  attribute :mapping_preset, :string, default: 'generic'
  attribute :login_field, :string, default: 'preferred_username,sub,login,userPrincipalName'
  attribute :email_field, :string, default: 'email,mail,userPrincipalName'
  attribute :firstname_field, :string, default: 'given_name,firstName,first_name,givenName'
  attribute :lastname_field, :string, default: 'family_name,lastName,last_name,sn'
  serialize :custom_fields, type: Hash, coder: JSON

  safe_attributes(
    'name', 'active', 'client_id', 'client_secret', 'authorize_url', 'token_url', 'userinfo_url', 'scope',
    'expected_issuer', 'expected_client_id', 'jwks_url', 'pkce', 'redirect_uri', 'logout_url', 'bypass_twofa',
    'mapping_preset', 'login_field', 'case_insensitive_login', 'email_field', 'firstname_field', 'lastname_field',
    'custom_fields', 'auto_create', 'update_existing', 'match_by_email', 'accounts', 'default_groups'
  )

  validates :name, presence: true, length: { maximum: 255 }, uniqueness: { case_sensitive: false }
  validates :expected_issuer, length: { maximum: 255 }
  validate :validate_issuer, :validate_accounts
  validate :validate_last_one, on: :update
  before_validation :wait_for_others
  before_destroy :wait_for_others, :keep_last_one

  scope :sorted, -> { order(:id) }

  class << self
    # The providers that people can sign in at now.
    def available
      BlessThisRedmineSso::Connection.enabled? ? where(active: true).sorted : none
    end
  end

  def client_secret
    read_ciphered_attribute(:client_secret)
  end

  # The form never shows the stored secret, so an empty field means unchanged.
  def client_secret=(value)
    write_ciphered_attribute(:client_secret, value) if value.present?
  end

  def custom_fields=(fields)
    super(fields.to_h.transform_keys(&:to_s).compact_blank)
  end

  # A mode always in the same spelling, so that two providers cannot share it.
  def accounts=(value)
    super((Integer(value.to_s, 10, exception: false) || value).to_s)
  end

  def problems
    BlessThisRedmineSso::Connection.problems(self)
  end

  def usable?
    active? && problems.empty?
  end

  # What its identities have as issuer.
  def identity_issuer
    SsoIdentity.issuer_for(expected_issuer)
  end

  # The mode that its accounts have, nil for accounts without one.
  def auth_source_id
    Integer(accounts, 10, exception: false)
  end

  # Whether an account that is not linked yet is one of this provider.
  def takes?(user)
    case accounts
    when ANY then others.none?
    when INTERNAL then user.auth_source_id.nil?
    when OWN then false
    else user.auth_source_id == auth_source_id
    end
  end

  # An account with the mode of another provider belongs to that one, whatever
  # it is linked to.
  def taken_by_other?(user)
    user.auth_source_id.present? && others.exists?(accounts: user.auth_source_id.to_s)
  end

  private

  # When two are saved or deleted at the same time, the second one is checked
  # against what the first one left.
  def wait_for_others
    self.class.sorted.lock.pluck(:id)
  end

  def others
    self.class.where.not(id: id)
  end

  def validate_issuer
    return if expected_issuer.blank?

    other = others.sorted.detect { |provider| provider.expected_issuer.present? && provider.identity_issuer == identity_issuer }
    errors.add(:base, message(:error_issuer_taken, name: other.name)) if other
  end

  # Every account belongs to one provider at most.
  def validate_accounts
    return errors.add(:base, message(:error_accounts_invalid)) unless [ANY, INTERNAL, OWN].include?(accounts) || auth_source_id

    if accounts == ANY
      errors.add(:base, message(:error_accounts_any)) if others.exists?
    elsif (other = others.find_by(accounts: ANY))
      errors.add(:base, message(:error_accounts_any_other, name: other.name))
    elsif accounts != OWN && (other = others.find_by(accounts: accounts))
      errors.add(:base, message(:error_accounts_taken, name: other.name))
    end
  end

  def validate_last_one
    errors.add(:base, message(:error_last_provider)) if active_changed?(to: false) && last_one?
  end

  def keep_last_one
    return unless active_in_database && last_one?

    errors.add(:base, message(:error_last_provider))
    throw :abort
  end

  # Without it nobody can sign in any more.
  def last_one?
    BlessThisRedmineSso::Connection.sso_only? && others.where(active: true).none?
  end

  def message(key, **)
    I18n.t(key, scope: :bless_this_redmine_sso, **)
  end
end
