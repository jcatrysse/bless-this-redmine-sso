# frozen_string_literal: true

# The connection in the settings becomes the first provider. Where none was
# filled in there is nothing to move, and the administrator adds the first one.
class MoveSettingsToFirstProvider < ActiveRecord::Migration[7.0]
  NAME = 'plugin_bless_this_redmine_sso'
  GLOBAL = %w[oauth_enabled oauth_sso_only oauth_sudo_max_age].freeze
  FLAGS = %w[pkce bypass_twofa auto_create update_existing match_by_email case_insensitive_login].freeze
  TEXTS = %w[client_id authorize_url token_url userinfo_url scope expected_issuer expected_client_id jwks_url
             redirect_uri logout_url mapping_preset login_field email_field firstname_field lastname_field
             default_groups].freeze
  CONNECTION = %w[oauth_client_id oauth_authorize_url oauth_token_url oauth_expected_issuer].freeze
  CUSTOM_FIELD = 'oauth_custom_field_'
  ON = %w[1 true yes on].freeze

  class StoredSetting < ApplicationRecord
    self.table_name = "#{table_name_prefix}settings#{table_name_suffix}"
  end

  class Provider < ApplicationRecord
    self.table_name = "#{table_name_prefix}sso_providers#{table_name_suffix}"
    serialize :custom_fields, coder: JSON
  end

  def up
    settings = stored_settings
    return if settings.nil?

    transaction do
      Provider.reset_column_information
      Provider.create!(attributes(settings)) if CONNECTION.any? { |key| settings[key].present? }
      store(settings.slice(*GLOBAL))
    end
  end

  def down
    Provider.reset_column_information
    provider = Provider.order(:id).first
    return if provider.nil?

    settings = (FLAGS + TEXTS).to_h { |name| ["oauth_#{name}", stored_value(provider[name])] }
    settings['oauth_provider_name'] = provider.name
    settings['oauth_client_secret'] = Redmine::Ciphering.decrypt_text(provider.client_secret).to_s
    settings['oauth_auth_source_id'] = provider.accounts[/\A\d+\z/].to_s
    (provider.custom_fields || {}).each { |id, keys| settings[CUSTOM_FIELD + id] = keys }
    transaction do
      store((stored_settings || {}).merge(settings))
      Provider.where(id: provider.id).delete_all
    end
  end

  private

  def attributes(settings)
    values = TEXTS.index_with { |name| settings["oauth_#{name}"].to_s }
    # A box that was not ticked is not in the settings, except for this one.
    settings = { 'oauth_case_insensitive_login' => '1' }.merge(settings)
    FLAGS.each { |name| values[name] = ON.include?(settings["oauth_#{name}"].to_s.downcase) }
    custom_fields = settings.select { |key, keys| key.start_with?(CUSTOM_FIELD) && keys.present? }
    values.merge(
      'name' => (settings['oauth_provider_name'].presence || 'OAuth Provider').first(255),
      'client_secret' => Redmine::Ciphering.encrypt_text(settings['oauth_client_secret'].to_s),
      'accounts' => settings['oauth_auth_source_id'].presence || 'any',
      'custom_fields' => custom_fields.transform_keys { |key| key.delete_prefix(CUSTOM_FIELD) }
    )
  end

  def stored_value(value)
    { true => '1', false => '0' }.fetch(value, value.to_s)
  end

  def stored_settings
    text = StoredSetting.where(name: NAME).pick(:value)
    return if text.blank?

    values = YAML.safe_load(text, permitted_classes: Rails.configuration.active_record.yaml_column_permitted_classes)
    values.is_a?(Hash) ? values.to_h.stringify_keys : {}
  end

  def store(settings)
    StoredSetting.where(name: NAME).delete_all
    StoredSetting.create!(name: NAME, value: settings.to_yaml, updated_on: Time.current)
  end
end
