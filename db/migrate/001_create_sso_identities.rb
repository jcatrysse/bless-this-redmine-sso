# frozen_string_literal: true

class CreateSsoIdentities < ActiveRecord::Migration[7.0]
  def change
    # A subject is case sensitive. PostgreSQL compares exactly by itself.
    exact = Redmine::Database.mysql? ? { collation: 'utf8mb4_bin' } : {}

    create_table :sso_identities do |t|
      t.integer :user_id, null: false
      t.string :issuer, limit: 255, null: false, **exact
      t.string :subject, limit: 255, null: false, **exact
      t.datetime :created_on, null: false
    end
    add_index :sso_identities, [:issuer, :subject], unique: true
    add_index :sso_identities, [:user_id, :issuer], unique: true
  end
end
