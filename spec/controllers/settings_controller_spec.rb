# frozen_string_literal: true

require_relative '../rails_helper'

if defined?(SettingsController) && defined?(Setting)
  RSpec.describe SettingsController, type: :controller do
    render_views

    let(:flags) do
      %w[oauth_enabled oauth_sso_only oauth_bypass_twofa oauth_pkce oauth_auto_create oauth_update_existing oauth_match_by_email]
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
      Setting.plugin_bless_this_redmine_sso = flags.to_h { |f| [f, '0'] }
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      expect(response).to have_http_status(:ok)
      flags.each { |f| expect(checkbox(f)['checked']).to be_nil, "#{f} should be unchecked" }
    end

    it "renders flags stored as '1' checked" do
      Setting.plugin_bless_this_redmine_sso = flags.to_h { |f| [f, '1'] }
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      flags.each { |f| expect(checkbox(f)['checked']).not_to be_nil, "#{f} should be checked" }
    end

    it 'says what is wrong with the connection, only when SSO is enabled' do
      Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '1', 'oauth_client_id' => 'cid' }
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      problems = Nokogiri::HTML(response.body).css('#errorExplanation li').map(&:text)
      expect(problems).to eq(['Authorization URL: not filled in', 'Token URL: not filled in', 'User Info URL: not filled in',
                              'Expected issuer: not filled in', 'Client Secret: not filled in'])

      Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '0' }
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      expect(Nokogiri::HTML(response.body).css('#errorExplanation')).to be_empty
    end

    it 'warns when a login field holds a name, which stays possible' do
      { 'name' => true, 'upn, displayName' => true, 'preferred_username,sub' => false, 'employee_code' => false }.each do |field, warned|
        Setting.plugin_bless_this_redmine_sso = { 'oauth_login_field' => field }
        get :plugin, params: { id: 'bless_this_redmine_sso' }
        page = Nokogiri::HTML(response.body)
        expect(page.at_css("input[name='settings[oauth_login_field]']")['value']).to eq(field)
        expect(page.at_css('#oauth_login_field_warning')['style'].blank?).to be(warned), field
      end
    end

    it 'shows the login fields of an earlier version without the display name' do
      Setting.plugin_bless_this_redmine_sso = { 'oauth_login_field' => 'name,preferred_username,sub' }
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      expect(Nokogiri::HTML(response.body).at_css("input[name='settings[oauth_login_field]']")['value']).to eq('preferred_username,sub')
    end

    describe 'the client secret' do
      let(:stored) { Setting.plugin_bless_this_redmine_sso['oauth_client_secret'] }

      before { Setting.plugin_bless_this_redmine_sso = { 'oauth_client_id' => 'cid', 'oauth_client_secret' => 'stored-value' } }

      def save(settings, id: 'bless_this_redmine_sso')
        post :plugin, params: { id: id, settings: settings }
        Setting.clear_cache
      end

      it 'is not in the page, which says that one is stored' do
        get :plugin, params: { id: 'bless_this_redmine_sso' }
        expect(response.body).not_to include('stored-value')
        expect(response.body).to include(I18n.t('bless_this_redmine_sso.hint_client_secret_keep'))
      end

      it 'stays when the field is left empty' do
        ['', '  '].each do |blank|
          save({ 'oauth_client_id' => 'new-cid', 'oauth_client_secret' => blank })
          expect(Setting.plugin_bless_this_redmine_sso).to include('oauth_client_id' => 'new-cid', 'oauth_client_secret' => 'stored-value')
        end
      end

      it 'stays when the form has no such field' do
        save({ 'oauth_client_id' => 'new-cid' })
        expect(stored).to eq('stored-value')
      end

      it 'is replaced when a new one is filled in' do
        save({ 'oauth_client_id' => 'cid', 'oauth_client_secret' => 'new-value' })
        expect(stored).to eq('new-value')
      end

      it 'comes from configuration.yml when it is there, and the page only names the key' do
        Redmine::Configuration.with('bless_this_sso_client_secret' => 'from-file') do
          expect(BlessThisRedmineSso::Connection.client_secret('oauth_client_secret' => 'stored-value')).to eq('from-file')
          get :plugin, params: { id: 'bless_this_redmine_sso' }
          expect(response.body).not_to match(/from-file|stored-value/)
          expect(response.body).to include('bless_this_sso_client_secret')
          expect(Nokogiri::HTML(response.body).css("input[name='settings[oauth_client_secret]']")).to be_empty
        end
        expect(BlessThisRedmineSso::Connection.client_secret('oauth_client_secret' => 'stored-value')).to eq('stored-value')
      end
    end

    describe 'the authentication mode' do
      let(:mode) { AuthSource.create!(name: "Mode #{SecureRandom.hex(4)}") }

      after { mode.destroy }

      def options
        Nokogiri::HTML(response.body).css("select[name='settings[oauth_auth_source_id]'] option")
      end

      it 'can be any mode of this Redmine, or none' do
        mode
        Setting.plugin_bless_this_redmine_sso = {}
        get :plugin, params: { id: 'bless_this_redmine_sso' }
        expect(options.map { |option| [option.text, option['value']] })
          .to eq([['Any account', '']] + AuthSource.order(:name).map { |source| [source.name, source.id.to_s] })
        expect(options.select { |option| option['selected'] }.map(&:text)).to be_empty.or eq(['Any account'])
        expect(response.body).not_to include('oauth_auth_source_warning')
      end

      it 'stays chosen, also when it does not exist any more' do
        Setting.plugin_bless_this_redmine_sso = { 'oauth_auth_source_id' => mode.id.to_s }
        get :plugin, params: { id: 'bless_this_redmine_sso' }
        expect(options.select { |option| option['selected'] }.map(&:text)).to eq([mode.name])

        mode.destroy
        get :plugin, params: { id: 'bless_this_redmine_sso' }
        expect(options.select { |option| option['selected'] }.pluck('value')).to eq([mode.id.to_s])
        expect(Nokogiri::HTML(response.body).at_css('#oauth_auth_source_warning').text).to include('no longer exists')
      end
    end

    it 'renders missing flags unchecked' do
      Setting.plugin_bless_this_redmine_sso = { 'oauth_provider_name' => 'X' }
      get :plugin, params: { id: 'bless_this_redmine_sso' }
      flags.each { |f| expect(checkbox(f)['checked']).to be_nil, "#{f} should be unchecked" }
    end
  end
end
