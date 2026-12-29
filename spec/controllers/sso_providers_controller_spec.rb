# frozen_string_literal: true

require_relative '../rails_helper'
require 'securerandom'

RSpec.describe SsoProvidersController, type: :controller do
  render_views

  let(:page) { Nokogiri::HTML(response.body) }
  let(:provider) do
    configure_sso('oauth_enabled' => '1', 'oauth_provider_name' => 'First', 'oauth_client_id' => 'cid',
                  'oauth_client_secret' => 'stored-value', 'oauth_expected_issuer' => 'https://first.example.com',
                  'oauth_authorize_url' => 'https://first.example.com/authorize', 'oauth_token_url' => 'https://first.example.com/token',
                  'oauth_userinfo_url' => 'https://first.example.com/userinfo')
  end
  let(:created) { [] }

  before do
    Redmine::SudoMode.disable!
    provider
    sign_in User.where(admin: true).first
  end

  after do
    Redmine::SudoMode.enable!
    created.each(&:destroy)
  end

  def sign_in(user)
    session[:user_id] = user.id
    session[:tk] = user.generate_session_token
  end

  def create_user(**attributes)
    user = User.new({ firstname: 'First', lastname: 'Last', language: 'en' }.merge(attributes))
    user.login = "sso_#{SecureRandom.hex(4)}"
    user.mail = "#{user.login}@example.net"
    user.password = user.password_confirmation = 'Passw0rd!Passw0rd'
    user.save!
    created << user
    user
  end

  def message(key, **)
    I18n.t(key, scope: :bless_this_redmine_sso, **)
  end

  def problems
    Nokogiri::HTML(response.body).css('#errorExplanation li').map(&:text)
  end

  # The form as somebody would send it, with the changes.
  def fields(changes = {})
    { name: 'Second', client_id: 'cid-2', client_secret: 'secret-2', authorize_url: 'https://second.example.com/authorize',
      token_url: 'https://second.example.com/token', userinfo_url: 'https://second.example.com/userinfo',
      expected_issuer: 'https://second.example.com', accounts: 'own' }.merge(changes)
  end

  it 'is only for administrators' do
    sign_in create_user
    requests = [-> { get :index }, -> { get :new }, -> { post :create, params: { sso_provider: fields } },
                -> { get :edit, params: { id: provider.id } }, -> { patch :update, params: { id: provider.id, sso_provider: { name: 'X' } } },
                -> { delete :destroy, params: { id: provider.id } }]
    requests.each do |request|
      request.call
      expect(response).to have_http_status(:forbidden)
    end
    expect(SsoProvider.pluck(:name)).to eq(['First'])
  end

  it 'asks for the password before a change' do
    Redmine::SudoMode.enable!
    allow(Redmine::SudoMode).to receive(:enabled?).and_return(true)
    delete :destroy, params: { id: provider.id }
    expect(page.at_css('#sudo_password')).not_to be_nil
    expect(SsoProvider.exists?(provider.id)).to be(true)
  end

  describe 'the list' do
    it 'has the accounts, the linked users and the state of every provider' do
      mode = AuthSource.create!(name: "Mode #{SecureRandom.hex(4)}")
      created << mode
      provider.update!(accounts: mode.id.to_s)
      add_sso_provider('oauth_provider_name' => 'Second', 'oauth_expected_issuer' => 'https://second.example.com')
        .update_columns(accounts: 'internal', active: false)
      2.times { |i| SsoIdentity.link(create_user, issuer: 'https://first.example.com', subject: "s-#{i}") }

      get :index

      rows = page.css('#sso-providers tbody tr').map { |row| row.css('td').first(4).map { |cell| cell.text.strip } }
      expect(rows).to eq([['First', 'https://first.example.com', mode.name, '2'],
                          ['Second', 'https://second.example.com', 'Accounts without an authentication mode', '0']])
      expect(page.css('#sso-providers tbody td.tick').map { |cell| cell.element_children.any? }).to eq([true, false])
      expect(page.at_css('#admin-menu a.selected').text).to include('BlessThis SSO')
    end

    it 'says what keeps an active provider from working' do
      provider.update!(token_url: '')
      get :index
      expect(problems).to eq(['First: Token URL: not filled in'])
    end

    it 'says that SSO is off' do
      get :index
      expect(page.css('#content .flash.warning')).to be_empty
      Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '0' }
      get :index
      expect(Nokogiri::HTML(response.body).at_css('#content .flash.warning').text).to include(message(:text_sso_off))
    end

    it 'works without providers' do
      SsoProvider.delete_all
      get :index
      expect(page.at_css('#content p.nodata')).not_to be_nil
    end
  end

  describe 'a new one' do
    before { provider.update!(accounts: 'internal') }

    it 'is made from the form' do
      expect { post :create, params: { sso_provider: fields } }.to change(SsoProvider, :count).by(1)
      expect(response).to redirect_to('/sso_providers')
      made = SsoProvider.sorted.last
      expect(made).to have_attributes(name: 'Second', client_id: 'cid-2', client_secret: 'secret-2', accounts: 'own', active: true)
      expect(made.usable?).to be(true)
    end

    it 'starts with accounts of its own, because every account belongs to one provider' do
      get :new
      expect(page.at_css('#sso_provider_accounts option[selected]')['value']).to eq('own')
      SsoProvider.delete_all
      get :new
      expect(Nokogiri::HTML(response.body).at_css('#sso_provider_accounts option[selected]')['value']).to eq('any')
    end

    it 'says beforehand that the first one still takes any account' do
      get :new
      expect(page.css('#content .flash.warning:not(#oauth_login_field_warning)')).to be_empty
      provider.update!(accounts: 'any')
      get :new
      text = Nokogiri::HTML(response.body).css('#content .flash.warning').text
      expect(text).to include(message(:error_accounts_any_other, name: 'First'))
    end

    it 'is not saved with errors, and keeps what was filled in but not the secret' do
      post :create, params: { sso_provider: fields(name: 'first', accounts: 'internal', expected_issuer: 'https://first.example.com') }
      expect(SsoProvider.count).to eq(1)
      expect(problems).to contain_exactly('Name has already been taken', message(:error_issuer_taken, name: 'First'),
                                          message(:error_accounts_taken, name: 'First'))
      expect(page.at_css('#sso_provider_client_id')['value']).to eq('cid-2')
      expect(response.body).not_to include('secret-2')
    end

    it 'takes only its own fields' do
      post :create, params: { sso_provider: fields(id: 99_999, created_on: '2001-01-01') }
      expect(SsoProvider.sorted.last).to have_attributes(id: be < 99_999, created_on: be > 1.day.ago)
    end
  end

  describe 'the form' do
    def edit
      get :edit, params: { id: provider.id }
      Nokogiri::HTML(response.body)
    end

    it 'is not there for a provider that does not exist' do
      get :edit, params: { id: 0 }
      expect(response).to have_http_status(:not_found)
    end

    it 'shows the flags as they are stored' do
      flags = %w[active pkce bypass_twofa auto_create update_existing match_by_email case_insensitive_login]
      [true, false].each do |value|
        provider.update_columns(flags.index_with(value))
        form = edit
        expect(flags.map { |flag| form.at_css("input[type=checkbox]#sso_provider_#{flag}")['checked'].present? }.uniq).to eq([value])
      end
    end

    it 'says what is wrong with the connection, only when it is used' do
      provider.update!(token_url: '', userinfo_url: 'http://first.example.com/userinfo')
      edit
      expect(problems).to eq(['Token URL: not filled in', message(:problem_insecure_url, setting: 'User Info URL')])
      provider.update!(active: false)
      edit
      expect(problems).to be_empty
    end

    it 'warns when a login field holds a name, which stays possible' do
      { 'name' => true, 'upn, displayName' => true, 'preferred_username,sub' => false, 'employee_code' => false }.each do |field, warned|
        provider.update!(login_field: field)
        form = edit
        expect(form.at_css('#sso_provider_login_field')['value']).to eq(field)
        expect(form.at_css('#oauth_login_field_warning')['style'].blank?).to be(warned), field
      end
    end

    it 'shows the login fields of an earlier version without the display name' do
      provider.update!(login_field: 'name,preferred_username,sub')
      expect(edit.at_css('#sso_provider_login_field')['value']).to eq('preferred_username,sub')
    end

    it 'maps the custom fields of users' do
      field = UserCustomField.create!(name: "Dept #{SecureRandom.hex(4)}", field_format: 'string')
      created << field
      patch :update, params: { id: provider.id, sso_provider: { custom_fields: { field.id => 'department' } } }
      expect(provider.reload.custom_fields).to eq(field.id.to_s => 'department')
      expect(edit.at_css("#sso_provider_custom_fields_#{field.id}")['value']).to eq('department')
      patch :update, params: { id: provider.id, sso_provider: { custom_fields: { field.id => '' } } }
      expect(provider.reload.custom_fields).to eq({})
    end

    describe 'the accounts' do
      let(:mode) { AuthSource.create!(name: "Mode #{SecureRandom.hex(4)}") }

      before { created << mode }

      def options(form)
        form.css('#sso_provider_accounts option')
      end

      it 'can be those of any mode of this Redmine' do
        expect(options(edit).map { |option| [option.text, option['value']] })
          .to eq([['Any account', 'any'], ['Accounts without an authentication mode', 'internal'], ['Only accounts that it creates', 'own']] +
                 AuthSource.order(:name).map { |source| [source.name, source.id.to_s] })
      end

      it 'stay chosen, also when the mode does not exist any more' do
        provider.update!(accounts: mode.id.to_s)
        form = edit
        expect(options(form).select { |option| option['selected'] }.map(&:text)).to eq([mode.name])
        expect(form.at_css('#oauth_auth_source_warning')).to be_nil

        mode.destroy
        form = edit
        expect(options(form).select { |option| option['selected'] }.pluck('value')).to eq([mode.id.to_s])
        expect(form.at_css('#oauth_auth_source_warning').text).to include('no longer exists')
      end
    end
  end

  describe 'the client secret' do
    def save(attributes)
      patch :update, params: { id: provider.id, sso_provider: attributes }
      expect(response).to redirect_to('/sso_providers')
      SsoProvider.find(provider.id)
    end

    it 'is not in the page, which says that one is stored' do
      get :edit, params: { id: provider.id }
      expect(response.body).not_to include('stored-value')
      expect(response.body).to include(message(:hint_client_secret_keep))
    end

    it 'stays when the field is left empty' do
      ['', '  '].each do |blank|
        expect(save(client_id: 'new-cid', client_secret: blank)).to have_attributes(client_id: 'new-cid', client_secret: 'stored-value')
      end
    end

    it 'stays when the form has no such field' do
      expect(save(client_id: 'new-cid').client_secret).to eq('stored-value')
    end

    it 'is replaced when a new one is filled in' do
      expect(save(client_secret: 'new-value').client_secret).to eq('new-value')
    end

    it 'is not written to the log' do
      filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
      expect(filter.filter('sso_provider' => { 'client_secret' => 'new-value', 'name' => 'First' }))
        .to eq('sso_provider' => { 'client_secret' => '[FILTERED]', 'name' => 'First' })
    end

    it 'comes from configuration.yml when it is there, and the page only names the key' do
      key = "bless_this_sso_client_secret_#{provider.id}"
      Redmine::Configuration.with(key => 'from-file') do
        expect(BlessThisRedmineSso::Connection.client_secret(provider)).to eq('from-file')
        get :edit, params: { id: provider.id }
        expect(response.body).not_to match(/from-file|stored-value/)
        expect(response.body).to include(key)
        expect(page.css('#sso_provider_client_secret')).to be_empty
      end
      expect(BlessThisRedmineSso::Connection.client_secret(provider)).to eq('stored-value')
    end
  end

  describe 'deleting' do
    it 'removes the provider and leaves the links of its users' do
      user = create_user
      SsoIdentity.link(user, issuer: 'https://first.example.com', subject: 's-1')
      delete :destroy, params: { id: provider.id }
      expect(response).to redirect_to('/sso_providers')
      expect(SsoProvider.exists?(provider.id)).to be(false)
      expect(user.sso_identities.count).to eq(1)
    end

    it 'is refused for the last active one in SSO-only mode, as is making it inactive' do
      Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '1', 'oauth_sso_only' => '1' }
      delete :destroy, params: { id: provider.id }
      expect(flash[:error]).to eq(ERB::Util.h(message(:error_last_provider)))
      patch :update, params: { id: provider.id, sso_provider: { active: '0' } }
      expect(problems).to eq([message(:error_last_provider)])
      expect(SsoProvider.pluck(:name, :active)).to eq([['First', true]])
    end
  end
end
