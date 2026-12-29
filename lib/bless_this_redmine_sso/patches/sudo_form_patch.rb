# frozen_string_literal: true

module BlessThisRedmineSso
  module Patches
    # Core's sudo form has no hook, so a user who can also confirm at the
    # provider gets a template that shows core's form and adds the button. The
    # form is left out for a user who has no password at all.
    module SudoFormPatch
      def render_sudo_form(param_names)
        locals = { provider: BlessThisRedmineSso::SudoConfirmation.provider_for(User.current),
                   password: BlessThisRedmineSso::SudoConfirmation.password_accepted?(User.current) }
        return super if locals == { provider: nil, password: true }

        @sudo_form ||= Redmine::SudoMode::Form.new
        @sudo_form.original_fields = params.slice(*param_names)
        no_store
        respond_to do |format|
          format.html { render 'oauth/sudo_form', locals: locals }
          format.js   { render 'oauth/sudo_form', locals: locals }
        end
      end
    end
  end
end
