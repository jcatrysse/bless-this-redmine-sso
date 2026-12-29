// The settings for all providers and the form of a provider (Administration >
// BlessThis SSO): who can open them, the SSO-only warning, the mapping presets,
// OpenID discovery against the fake provider (success, failure, refused for
// non-admins), and saving.
import { e2e } from '../../.codex/e2e/lib.mjs';
import { startIdp, IDP } from './_fake_idp.mjs';
import { configure, rails, check, openProviders, submitForm } from './_sso.mjs';

const idp = await startIdp();
const t = await e2e('settings');
const SETTINGS = '/settings/plugin/bless_this_redmine_sso';
try {
  configure({ oauth_enabled: '0', oauth_authorize_url: '', oauth_token_url: '', oauth_userinfo_url: '', oauth_jwks_url: '', oauth_expected_issuer: '' });

  await t.login('admin');
  await t.go('/admin');
  const item = t.page.locator('#admin-menu a.bless-this-sso, a.bless-this-sso');
  check(t, (await item.locator('svg').count()) === 1, 'admin menu item has a sprite icon');
  await t.shot('admin-menu', 'Administration menu: "BlessThis SSO" with the user icon like the core entries');
  await item.first().click();
  await t.settle();
  check(t, new URL(t.page.url()).pathname === '/sso_providers', 'menu item opens the list of providers');
  await t.shot('list', 'Administration » BlessThis SSO: the providers, with a notice that SSO is off');
  await t.page.click('#content .contextual a.icon-settings');
  await t.settle();
  check(t, new URL(t.page.url()).pathname === SETTINGS, 'the settings for all providers');
  await t.shot('page', 'Plugin settings page as admin', { full: true });
  check(t, (await t.page.locator('#errorExplanation').count()) === 0, 'SSO off: no list of problems');

  // SSO-only warning appears with the checkbox
  await t.page.check('#oauth_sso_only_checkbox');
  check(t, await t.page.locator('#oauth_sso_only_warning').isVisible(), 'SSO-only warning visible');
  await t.page.locator('#oauth_sso_only_warning').scrollIntoViewIfNeeded();
  await t.shot('sso-only-warning', 'Ticking SSO-only shows the lock-out warning with the recovery commands', { full: false });
  await t.page.uncheck('#oauth_sso_only_checkbox');
  await t.page.check('#settings_oauth_enabled');
  await submitForm(t);
  check(t, (await t.page.locator('#flash_notice').count()) === 1 && (await t.page.isChecked('#settings_oauth_enabled')), 'settings saved');
  check(t, (await t.page.locator('#errorExplanation li').count()) === 4, 'SSO on: what is missing is listed');
  await t.page.click('#settings a[href="/sso_providers"]');
  await t.page.click('#sso-providers td.name a');
  await t.page.waitForSelector('#sso-provider-form');
  await t.settle();
  await t.shot('provider', 'The form of the provider');

  // mapping preset fills the claim fields
  await t.page.selectOption('#sso_provider_mapping_preset', 'microsoft');
  check(t, (await t.page.inputValue('#sso_provider_login_field')) === 'userPrincipalName', 'Microsoft preset fills the login claim');
  await t.page.locator('#sso_provider_mapping_preset').scrollIntoViewIfNeeded();
  await t.shot('mapping-preset', 'Choosing the Microsoft preset fills login/email/name claims (userPrincipalName, mail, givenName, sn)', { full: false });
  await t.page.selectOption('#sso_provider_mapping_preset', 'generic');

  // discovery: failure, then success
  await t.page.selectOption('#oauth_discovery_provider', 'custom');
  await t.page.fill('#oauth_discovery_url', `${IDP}/no-such-discovery`);
  await t.page.click('#oauth_discovery_button');
  await t.page.waitForSelector('#oauth_discovery_result.error', { timeout: 15000 });
  t.check('discovery failure', { requests: ['422 fetch /oauth/discover'] });
  await t.page.locator('#oauth_discovery_result').scrollIntoViewIfNeeded();
  await t.shot('discovery-failure', 'Discovery against a URL that answers 404: an error under the button, no field changed', { full: false });

  await t.page.fill('#oauth_discovery_url', `${IDP}/.well-known/openid-configuration`);
  await t.page.click('#oauth_discovery_button');
  await t.page.waitForSelector('#oauth_discovery_result.notice', { timeout: 15000 });
  t.check('discovery success');
  check(t, (await t.page.inputValue('#sso_provider_authorize_url')) === `${IDP}/authorize`, 'discovery fills the authorize URL');
  check(t, (await t.page.inputValue('#sso_provider_jwks_url')) === `${IDP}/jwks`, 'discovery fills the JWKS URL');
  check(t, (await t.page.inputValue('#sso_provider_expected_issuer')) === IDP, 'discovery fills the issuer');
  await t.shot('discovery-success', 'Discovery from the provider\'s openid-configuration fills endpoints, issuer and JWKS URL', { full: true });

  // save (sudo mode asks for the password)
  await t.page.fill('#sso_provider_client_id', 'redmine-e2e');
  await t.page.fill('#sso_provider_client_secret', 'e2e-client-secret');
  await t.page.fill('#sso_provider_name', 'FakeIdP saved');
  await submitForm(t);
  check(t, (await t.page.locator('#flash_notice').count()) === 1, 'provider saved');
  const saved = JSON.parse(rails(`puts SsoProvider.sorted.first.slice(:active, :name, :authorize_url, :jwks_url).to_json`));
  check(t, saved.active === true && saved.name === 'FakeIdP saved' && saved.authorize_url === `${IDP}/authorize` && saved.jwks_url === `${IDP}/jwks`, `stored: ${JSON.stringify(saved)}`);
  await t.shot('saved', 'Saved after the sudo password: notice shown, values from discovery stored', { full: false });
  await t.anonymous();
  await t.go('/login');
  check(t, (await t.page.locator('.oauth-login-submit').inputValue()).includes('FakeIdP saved'), 'login button uses the saved provider name');
  await t.shot('login-button-after-save', 'Login page after saving: the button carries the saved provider name');

  // the stored secret is not sent to the browser; an empty field keeps it
  await t.login('admin');
  await openProviders(t, 'FakeIdP');
  check(t, (await t.page.inputValue('#sso_provider_client_secret')) === '' && !(await t.page.content()).includes('e2e-client-secret'), 'the stored secret is not in the page');
  await t.page.locator('#sso_provider_client_secret').scrollIntoViewIfNeeded();
  await t.shot('secret-not-shown', 'The stored client secret is not shown; the hint says that leaving the field empty keeps it', { full: false });
  await submitForm(t);
  check(t, rails(`puts SsoProvider.sorted.first.client_secret`) === 'e2e-client-secret', 'saving with an empty secret keeps the stored one');

  // a name as login field: possible, with a warning that follows the field
  await openProviders(t, 'FakeIdP');
  const warning = t.page.locator('#oauth_login_field_warning');
  check(t, !(await warning.isVisible()), 'no warning for the usual login fields');
  await t.page.fill('#sso_provider_login_field', 'upn, name');
  check(t, await warning.isVisible(), 'warning as soon as a name is a login field');
  await t.page.selectOption('#sso_provider_mapping_preset', 'microsoft');
  check(t, !(await warning.isVisible()), 'the warning goes when a preset replaces the field');
  await t.page.selectOption('#sso_provider_mapping_preset', 'generic');
  await t.page.fill('#sso_provider_login_field', 'name');
  await submitForm(t);
  await openProviders(t, 'FakeIdP');
  check(t, (await t.page.inputValue('#sso_provider_login_field')) === 'name' && (await warning.isVisible()), 'the chosen field is saved, and the warning stays');
  await warning.scrollIntoViewIfNeeded();
  await t.shot('login-field-warning', 'A name as login field is saved as chosen; the page warns that a name is not unique', { full: false });
  await t.page.fill('#sso_provider_login_field', 'preferred_username');

  // settings that make every login fail are listed, with what to change
  await t.page.fill('#sso_provider_expected_issuer', 'https://login.microsoftonline.com/common/v2.0');
  await t.page.fill('#sso_provider_token_url', 'http://id.example.net/token');
  await submitForm(t);
  check(t, (await t.page.locator('#errorExplanation li').count()) === 2, `two problems listed (${await t.page.locator('#errorExplanation').textContent().catch(() => 'none')})`);
  await t.shot('problems-listed', 'The list, saved with a Microsoft issuer for every tenant and a token URL without https: the page says what to correct', { full: false });
  await t.anonymous();
  await t.go('/login');
  await t.page.click('.oauth-login-submit');
  await t.settle();
  check(t, new URL(t.page.url()).pathname === '/login' && (await t.page.locator('#flash_error').count()) === 1, 'no login with those settings');

  // refusals: settings page and discovery endpoint are admin only
  for (const who of ['manager', 'reporter', 'outsider']) {
    await t.login(who);
    await t.go('/sso_providers', { status: 403 });
    await t.go(SETTINGS, { status: 403 });
    const res = await t.page.request.post(t.BASE + '/oauth/discover', {
      data: { discovery_url: `${IDP}/.well-known/openid-configuration` },
      headers: { 'X-CSRF-Token': await t.page.locator('meta[name=csrf-token]').getAttribute('content') },
    });
    check(t, res.status() === 403, `${who}: POST /oauth/discover refused (${res.status()})`);
    await t.shot(`refused-${who}`, `${who} (not admin): the settings and the providers answer 403, and POST /oauth/discover answers 403`);
  }
  await t.anonymous();
  await t.go(SETTINGS);
  check(t, new URL(t.page.url()).pathname === '/login', 'anonymous: settings page asks to log in');
  const anon = await t.page.request.post(t.BASE + '/oauth/discover', { data: {}, maxRedirects: 0 });
  check(t, [302, 401, 403, 422].includes(anon.status()), `anonymous: POST /oauth/discover refused (${anon.status()})`);
  await t.shot('refused-anonymous', 'Anonymous: the settings page sends to /login; POST /oauth/discover is refused');
} finally {
  configure();
  await idp.close();
  await t.done();
}
