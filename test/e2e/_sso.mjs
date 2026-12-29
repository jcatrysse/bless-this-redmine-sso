// Shared by the SSO scenarios: plugin settings through `rails runner` on the
// running instance's database, and the SSO login through the fake provider.
import { execFileSync } from 'node:child_process';
import { IDP, CLIENT_ID, CLIENT_SECRET } from './_fake_idp.mjs';

const REDMINE_DIR = process.env.REDMINE_DIR || 'redmine';

// Runs Ruby in the server's environment (production by default) and returns stdout.
export function rails(code) {
  return execFileSync('bundle', ['exec', 'rails', 'runner', code], {
    cwd: REDMINE_DIR,
    env: { ...process.env, RAILS_ENV: process.env.RMP_SERVER_ENV || 'production' },
    stdio: ['ignore', 'pipe', 'inherit'],
  }).toString().trim();
}

export const DEFAULTS = {
  oauth_enabled: '1', oauth_sso_only: '0', oauth_provider_name: 'FakeIdP',
  oauth_client_id: CLIENT_ID, oauth_client_secret: CLIENT_SECRET,
  oauth_authorize_url: `${IDP}/authorize`, oauth_token_url: `${IDP}/token`,
  oauth_userinfo_url: `${IDP}/userinfo`, oauth_jwks_url: `${IDP}/jwks`,
  oauth_expected_issuer: IDP, oauth_expected_client_id: '', oauth_scope: 'openid email profile',
  oauth_redirect_uri: '', oauth_logout_url: '', oauth_pkce: '1', oauth_bypass_twofa: '1',
  oauth_mapping_preset: 'generic', oauth_login_field: 'preferred_username', oauth_email_field: 'email',
  oauth_firstname_field: 'given_name', oauth_lastname_field: 'family_name',
  oauth_auto_create: '1', oauth_update_existing: '1', oauth_match_by_email: '0',
  oauth_case_insensitive_login: '1', oauth_default_groups: '',
};

const GLOBAL = ['oauth_enabled', 'oauth_sso_only', 'oauth_sudo_max_age'];
const attribute = (key) => ({ oauth_auth_source_id: 'accounts' }[key] || key.replace(/^oauth_(provider_)?/, ''));

// One provider with DEFAULTS + overrides, and the settings for all providers.
// "<group:Name>" and "<cf:Name>" are resolved to ids on the server.
export function configure(overrides = {}) {
  const settings = { oauth_auth_source_id: 'any', ...DEFAULTS, ...overrides };
  return rails(`
    s = JSON.parse(${JSON.stringify(JSON.stringify(settings))})
    s.transform_values! { |v| v.to_s.gsub(/<group:([^>]+)>/) { Group.find_by!(lastname: $1).id.to_s } }
    s.keys.grep(/<cf:/).each { |k| s[k.sub(/<cf:([^>]+)>/) { UserCustomField.find_by!(name: $1).id.to_s }] = s.delete(k) }
    fields, s = s.partition { |k, _| k.start_with?('oauth_custom_field_') }.map(&:to_h)
    Setting.plugin_bless_this_redmine_sso = s.slice(*%w[${GLOBAL.join(' ')}])
    SsoProvider.delete_all
    provider = SsoProvider.new(s.except(*%w[${GLOBAL.join(' ')}]).transform_keys { |k| k == 'oauth_auth_source_id' ? 'accounts' : k.sub(/\\Aoauth_(provider_)?/, '') })
    provider.custom_fields = fields.transform_keys { |k| k.delete_prefix('oauth_custom_field_') }
    provider.save!
    puts provider.id`);
}

// A second provider next to the one of configure().
export function addProvider(attributes) {
  return rails(`puts SsoProvider.create!(JSON.parse(${JSON.stringify(JSON.stringify(attributes))})).id`);
}

// What is stored for the first provider, or for all of them, as JSON.
export function stored(key) {
  return GLOBAL.includes(key)
    ? rails(`puts Setting.plugin_bless_this_redmine_sso['${key}'].inspect`)
    : rails(`puts SsoProvider.sorted.first.public_send(:${attribute(key)}).inspect`);
}

// Saves the form of a provider or the settings, with the sudo password when asked.
export async function submitForm(t) {
  await t.page.locator('#content form input[type=submit][name=commit]').last().click();
  await t.settle();
  await t.sudo();
}

// Opens the providers the way an administrator does.
export async function openProviders(t, name = null) {
  await t.go('/admin');
  await t.page.locator('#admin-menu a.bless-this-sso').click();
  await t.page.waitForSelector('#content a.icon-add');
  if (!name) return;
  await t.page.locator('#sso-providers td.name a', { hasText: name }).first().click();
  await t.page.waitForSelector('#sso-provider-form');
  await t.settle();
}

// Clicks the SSO button on /login (or follows the SSO-only redirect from
// `start`), picks `who` at the provider and waits until the browser is back.
export async function ssoLogin(t, who, { start = '/login', button = true } = {}) {
  await t.page.goto(t.BASE + start);
  if (button) await t.page.click('.oauth-login-submit');
  await t.page.waitForURL(u => u.href.startsWith(IDP), { timeout: 15000 });
  await t.page.click(`#as-${who}`);
  await t.page.waitForURL(u => u.href.startsWith(t.BASE), { timeout: 15000 });
  await t.settle();
}

// The login shown in the account menu, or null when anonymous.
export async function loggedInAs(page) {
  const el = page.locator('#account .user-login, #loggedas a');
  return (await el.count()) ? (await el.first().textContent()).trim().replace(/^@/, '') : null;
}

export function check(t, ok, what) {
  if (!ok) t.problems.push(`expectation failed: ${what}`);
}

// Opens the account menu so a screenshot shows who is logged in (@login).
export async function showAccount(page) {
  const trigger = page.locator('#account .dropdown-trigger');
  if (await trigger.count()) await trigger.click();
}
