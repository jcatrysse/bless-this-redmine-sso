# frozen_string_literal: true

require_relative '../../db/migrate/003_move_settings_to_first_provider'

# Sets up SSO from the settings as they were with a single provider, through
# the same conversion as the migration, so the specs also cover what an update
# makes of an existing configuration.
module SsoSettings
  GLOBAL = MoveSettingsToFirstProvider::GLOBAL

  def configure_sso(settings)
    SsoProvider.delete_all
    Setting.plugin_bless_this_redmine_sso = settings.slice(*GLOBAL)
    @sso_provider = add_sso_provider(settings)
    # The specs of the controller also call its private methods.
    if respond_to?(:controller) && controller.is_a?(OauthController)
      controller.instance_variable_set(:@provider, @sso_provider)
      session[:oauth_provider_id] = @sso_provider.id
    end
    @sso_provider
  end

  def add_sso_provider(settings)
    attributes = MoveSettingsToFirstProvider.new.send(:attributes, settings)
    provider = SsoProvider.new(attributes.except('client_secret'))
    provider[:client_secret] = attributes['client_secret']
    provider.save!(validate: false)
    provider
  end
end

RSpec.configure { |config| config.include SsoSettings }
