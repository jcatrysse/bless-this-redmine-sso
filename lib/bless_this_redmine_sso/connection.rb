# frozen_string_literal: true

module BlessThisRedmineSso
  # Reads the connection settings, for the controller, the settings page and
  # the rake tasks alike.
  module Connection
    # `name` is a display name in OpenID Connect: users can often change it and
    # it is not unique, so it never identifies a login, whatever is configured.
    REFUSED_LOGIN_KEYS = %w[name].freeze

    class << self
      # The user info keys that may hold the login, in the configured order.
      def login_keys(settings)
        settings['oauth_login_field'].to_s.split(',').map(&:strip).reject(&:blank?) - REFUSED_LOGIN_KEYS
      end
    end
  end
end
