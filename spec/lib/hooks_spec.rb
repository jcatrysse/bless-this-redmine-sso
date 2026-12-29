# frozen_string_literal: true

require_relative '../rails_helper'

if defined?(BlessThisRedmineSso::Hooks) && defined?(Setting)
  RSpec.describe AccountController, type: :controller do
    render_views

    let(:html) { Nokogiri::HTML(response.body) }

    def show_login(settings = {}, params = {})
      configure_sso({ 'oauth_enabled' => '1', 'oauth_sso_only' => '0', 'oauth_provider_name' => 'Example' }.merge(settings))
      yield if block_given?
      get :login, params: params
    end

    describe 'BlessThisRedmineSso::Hooks#view_account_login_top' do
      it 'adds a hidden back_url field when present' do
        show_login({}, back_url: 'https://example.com/issues/7')
        expect(html.at_css('#oauth-login input[name=back_url]')['value']).to eq('https://example.com/issues/7')
      end

      it 'escapes the provider name in the button' do
        name = '"><img src=x onerror=alert(1)>'
        show_login('oauth_provider_name' => name, 'oauth_logout_url' => 'https://id.example.com/logout') do
          add_sso_provider('oauth_provider_name' => 'Second')
        end

        expect(html.css('#oauth-login img, #oauth-logout-links img')).to be_empty
        expect(html.at_css('#oauth-login input[type=submit]')['value']).to eq("Login with #{name}")
        expect(html.at_css('#oauth-logout-links a').text.strip).to eq("SSO Logout (#{name})")
      end

      it 'omits the hidden field when no back_url is provided' do
        show_login
        expect(html.css('#oauth-login')).not_to be_empty
        expect(html.css('#oauth-login input[name=back_url]')).to be_empty
      end

      it 'has a button for every active provider, and a logout link for those with a logout address' do
        second = nil
        show_login('oauth_logout_url' => 'https://id.example.com/logout') do
          second = add_sso_provider('oauth_provider_name' => 'Second')
          add_sso_provider('oauth_provider_name' => 'Off').update_columns(active: false)
        end

        buttons = html.css('#oauth-login form').map { |form| [form.at_css('input[name=provider]')['value'], form.at_css('input[type=submit]')['value']] }
        expect(buttons).to eq([[@sso_provider.id.to_s, 'Login with Example'], [second.id.to_s, 'Login with Second']])
        expect(html.css('#oauth-logout-links a').map { |a| [a.text.strip, a['href']] })
          .to eq([['SSO Logout (Example)', 'https://id.example.com/logout']])
        expect(html.at_css('input[type=password]')).not_to be_nil
      end

      it 'has the short text on the logout link of a single provider' do
        show_login('oauth_logout_url' => 'https://id.example.com/logout')
        expect(html.css('#oauth-logout-links a').map { |a| a.text.strip }).to eq(['SSO Logout'])
      end

      it 'shows nothing when SSO is off, or without an active provider' do
        show_login('oauth_enabled' => '0')
        expect(html.css('#oauth-login, #oauth-logout-links')).to be_empty

        show_login { @sso_provider.update_columns(active: false) }
        expect(html.css('#oauth-login, #oauth-logout-links')).to be_empty
        expect(html.at_css('input[type=password]')).not_to be_nil
      end
    end
  end
else
  RSpec.describe 'BlessThisRedmineSso::Hooks' do
    it 'is skipped because the Redmine environment is unavailable' do
      skip 'Hooks are only available within a Redmine environment.'
    end
  end
end
