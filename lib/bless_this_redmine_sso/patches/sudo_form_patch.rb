# frozen_string_literal: true

module BlessThisRedmineSso
  module Patches
    # Core's sudo form has no hook, so a user who can also confirm at the
    # provider gets a template that shows core's form and adds the button.
    module SudoFormPatch
      def render_sudo_form(param_names)
        return super unless BlessThisRedmineSso::SudoConfirmation.offered_to?(User.current)

        @sudo_form ||= Redmine::SudoMode::Form.new
        @sudo_form.original_fields = params.slice(*param_names)
        no_store
        respond_to do |format|
          format.html { render 'oauth/sudo_form' }
          format.js   { render 'oauth/sudo_form' }
        end
      end
    end
  end
end
