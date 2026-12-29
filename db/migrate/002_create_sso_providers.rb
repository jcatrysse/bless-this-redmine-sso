# frozen_string_literal: true

class CreateSsoProviders < ActiveRecord::Migration[7.0]
  # What was a text setting can be longer than a string column. MySQL has no
  # defaults for text, those are in the model.
  TEXTS = [:client_id, :client_secret, :authorize_url, :token_url, :userinfo_url, :scope, :expected_client_id,
           :jwks_url, :redirect_uri, :logout_url, :login_field, :email_field, :firstname_field, :lastname_field,
           :custom_fields, :default_groups].freeze

  def change
    create_table :sso_providers do |t|
      t.string :name, null: false
      t.boolean :active, null: false, default: true
      t.string :expected_issuer
      TEXTS.each { |name| t.text name }
      t.string :mapping_preset
      t.string :accounts, null: false, default: 'any'
      t.boolean :pkce, null: false, default: true
      t.boolean :bypass_twofa, null: false, default: true
      t.boolean :auto_create, null: false, default: false
      t.boolean :update_existing, null: false, default: true
      t.boolean :match_by_email, null: false, default: false
      t.boolean :case_insensitive_login, null: false, default: true
      t.datetime :created_on, null: false
      t.datetime :updated_on, null: false
    end
    add_index :sso_providers, :name, unique: true
  end
end
