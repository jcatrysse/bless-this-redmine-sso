# frozen_string_literal: true

# An account belongs to one provider. Of a user with identities at several
# issuers, the one at the provider stays; without a provider of its own, the
# last one. The others were of an issuer that was configured before.
class LimitSsoIdentitiesToOnePerUser < ActiveRecord::Migration[7.0]
  class Identity < ApplicationRecord
    self.table_name = "#{table_name_prefix}sso_identities#{table_name_suffix}"
  end

  class Provider < ApplicationRecord
    self.table_name = "#{table_name_prefix}sso_providers#{table_name_suffix}"
  end

  def up
    issuers = Provider.pluck(:expected_issuer).map { |issuer| SsoIdentity.issuer_for(issuer) }
    double = Identity.group(:user_id).having('COUNT(*) > 1').pluck(:user_id)
    Identity.where(user_id: double).order(:id).to_a.group_by(&:user_id).each_value do |identities|
      kept = identities.reverse.detect { |identity| issuers.include?(identity.issuer) } || identities.last
      (identities - [kept]).each { |identity| say "user #{identity.user_id}: link to #{identity.issuer} removed" }
      Identity.where(id: (identities - [kept]).map(&:id)).delete_all
    end
    add_index :sso_identities, :user_id, unique: true
    remove_index :sso_identities, [:user_id, :issuer]
  end

  def down
    add_index :sso_identities, [:user_id, :issuer], unique: true
    remove_index :sso_identities, :user_id
  end
end
