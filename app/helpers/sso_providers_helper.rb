# frozen_string_literal: true

module SsoProvidersHelper
  # The text of one of the locale keys of this plugin.
  def sso_text(key, **)
    l(key, scope: :bless_this_redmine_sso, **)
  end

  def sso_hint(key, **)
    content_tag('em', sso_text(key, **), class: 'info')
  end

  def sso_accounts_label(provider, auth_source_names)
    case provider.accounts
    when SsoProvider::ANY then sso_text(:label_auth_source_any)
    when SsoProvider::INTERNAL then sso_text(:label_accounts_internal)
    when SsoProvider::OWN then sso_text(:label_accounts_own)
    else auth_source_names[provider.auth_source_id] || "##{provider.accounts}"
    end
  end

  def sso_accounts_options(provider)
    names = AuthSource.order(:name).pluck(:id, :name).to_h
    values = [SsoProvider::ANY, SsoProvider::INTERNAL, SsoProvider::OWN, *names.keys.map(&:to_s)] | [provider.accounts]
    options_for_select(values.map { |value| [sso_accounts_label(SsoProvider.new(accounts: value), names), value] }, provider.accounts)
  end
end
