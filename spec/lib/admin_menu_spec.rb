# frozen_string_literal: true

require_relative '../rails_helper'

if defined?(Redmine::MenuManager)
  RSpec.describe 'BlessThis SSO admin menu item' do
    let(:item) { Redmine::MenuManager.items(:admin_menu).detect { |i| i.name == :bless_this_sso } }

    it 'is registered and points to the list of providers' do
      expect(item).not_to be_nil
      # core turns 'sso_providers' into '/sso_providers' once the menu has been rendered
      expect(item.url[:controller].to_s.delete_prefix('/')).to eq('sso_providers')
      expect(item.url).to include(action: 'index')
    end

    # Redmine 6+ draws menu icons from the SVG sprite (MenuItem#icon); the
    # icon-* CSS classes no longer show anything. Redmine 5.1 has no #icon and
    # ignores the option, keeping the CSS class.
    it 'carries a sprite icon on Redmine 6 and later' do
      skip 'Redmine < 6 has no sprite icons' unless item.respond_to?(:icon)
      expect(item.icon).to eq('user')
    end
  end
end
