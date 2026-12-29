Redmine::Plugin.register :bless_this_redmine_sso do
  name 'BlessThis Redmine SSO Plugin'
  author 'Blessthis.software'
  description 'OAuth/OpenID Connect SSO integration for Redmine with configurable providers'
    version '2.0.0'
  url 'https://blessthis.software'
  author_url 'https://blessthis.software'

  requires_redmine :version_or_higher => '5.0.0'

  settings :default => {
    'oauth_enabled' => false,
    'oauth_sso_only' => false,
    'oauth_sudo_max_age' => '5'
  }, :partial => 'settings/bless_this_redmine_sso_settings'

  menu :admin_menu, :bless_this_sso, { :controller => 'sso_providers', :action => 'index' }, :caption => :menu_bless_this_sso, :icon => 'user', :html => {:class => 'icon icon-user'}
end

require_relative 'lib/bless_this_redmine_sso/hooks'
require_relative 'lib/bless_this_redmine_sso/discovery'
require_relative 'lib/bless_this_redmine_sso/patches/account_controller_patch'
require_relative 'lib/bless_this_redmine_sso/patches/user_patch'

ApplicationController.prepend(BlessThisRedmineSso::Patches::SudoFormPatch)

# Core does not know that this parameter is a secret.
Rails.application.config.filter_parameters << :client_secret
