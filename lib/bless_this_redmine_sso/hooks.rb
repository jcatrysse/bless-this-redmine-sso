module BlessThisRedmineSso
  class Hooks < Redmine::Hook::ViewListener
    render_on :view_account_login_top, partial: 'oauth/login_page'

    def view_layouts_base_html_head(_context = {})
      stylesheet_link_tag('bless_this_redmine_sso', plugin: 'bless_this_redmine_sso')
    end
  end
end
