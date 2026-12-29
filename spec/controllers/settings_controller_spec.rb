# frozen_string_literal: true

require_relative '../rails_helper'

if defined?(SettingsController) && defined?(Setting)
  RSpec.describe SettingsController, type: :controller do
    render_views

    let(:flags) do
      %w[oauth_enabled oauth_sso_only]
    end

    before do
      Redmine::SudoMode.disable! if defined?(Redmine::SudoMode)
      admin = User.where(admin: true).first
      session[:user_id] = admin.id
      session[:tk] = admin.generate_session_token
    end

    after { Redmine::SudoMode.enable! if defined?(Redmine::SudoMode) }

    def checkbox(name)
      Nokogiri::HTML(response.body).at_css("input[type=checkbox][name='settings[#{name}]']")
    end

    # Rake tasks and the documented SQL recovery store '0'; check_box_tag
    # treats that string as checked, and saving the form then switched the
    # flag (SSO-only mode included) back on.
    it "renders flags stored as '0' unchecked" do
      Setting.plugin_bless_this_redmine_sso = flags.index_with('0')
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      expect(response).to have_http_status(:ok)
      flags.each { |f| expect(checkbox(f)['checked']).to be_nil, "#{f} should be unchecked" }
    end

    it "renders flags stored as '1' checked" do
      Setting.plugin_bless_this_redmine_sso = flags.index_with('1')
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      flags.each { |f| expect(checkbox(f)['checked']).not_to be_nil, "#{f} should be checked" }
    end

    it 'says what is wrong with the active providers, only when SSO is enabled' do
      configure_sso('oauth_enabled' => '1', 'oauth_client_id' => 'cid', 'oauth_provider_name' => 'First')
      add_sso_provider('oauth_provider_name' => 'Off').update_columns(active: false)
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      problems = Nokogiri::HTML(response.body).css('#errorExplanation li').map(&:text)
      expect(problems).to eq(['First: Authorization URL: not filled in', 'First: Token URL: not filled in',
                              'First: User Info URL: not filled in', 'First: Expected issuer: not filled in',
                              'First: Client Secret: not filled in'])

      SsoProvider.update_all(active: false)
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      expect(Nokogiri::HTML(response.body).css('#errorExplanation li').map(&:text))
        .to eq(['There is no active OAuth provider to sign in at'])

      Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '0' }
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      expect(Nokogiri::HTML(response.body).css('#errorExplanation')).to be_empty
    end

    it 'links to the providers and keeps only what is the same for all of them' do
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      page = Nokogiri::HTML(response.body)
      expect(page.at_css('#settings a[href="/sso_providers"]').text).to eq('OAuth providers')
      expect(page.css('#settings [name^="settings["]').pluck('name').uniq)
        .to eq(['settings[oauth_enabled]', 'settings[oauth_sso_only]', 'settings[oauth_sudo_max_age]'])
    end

    it 'renders missing flags unchecked' do
      Setting.plugin_bless_this_redmine_sso = { 'oauth_sudo_max_age' => '7' }
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      flags.each { |f| expect(checkbox(f)['checked']).to be_nil, "#{f} should be unchecked" }
    end
  end
end
