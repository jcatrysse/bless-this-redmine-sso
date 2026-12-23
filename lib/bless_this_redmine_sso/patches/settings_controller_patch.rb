# frozen_string_literal: true

module BlessThisRedmineSso
  module Patches
    # The settings form never shows the stored client secret, so an empty field
    # means "unchanged": put the stored value back before core saves the form.
    module SettingsControllerPatch
      def plugin
        if request.post? && params[:id].to_s == 'bless_this_redmine_sso' && params[:settings].respond_to?(:key?) &&
           params[:settings][:oauth_client_secret].blank?
          params[:settings][:oauth_client_secret] = Setting.plugin_bless_this_redmine_sso['oauth_client_secret'].to_s
        end

        super
      end
    end
  end
end

unless SettingsController < BlessThisRedmineSso::Patches::SettingsControllerPatch
  SettingsController.prepend(BlessThisRedmineSso::Patches::SettingsControllerPatch)
end
