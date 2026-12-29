// Several providers: an administrator adds, changes and removes one, everybody
// signs in with the button of their own company, and an identity of one company
// never gets an account of the other. In SSO-only mode the buttons have a page
// of their own, and sudo mode is confirmed at the provider of the account.
import { e2e } from '../../.codex/e2e/lib.mjs';
import { startIdp, IDP, IDP_PORT } from './_fake_idp.mjs';
import { configure, rails, addProvider, openProviders, submitForm, loggedInAs, check, showAccount } from './_sso.mjs';

const SECOND = `http://127.0.0.1:${IDP_PORT + 1}`;
const idp = await startIdp();
const second = await startIdp({ port: IDP_PORT + 1, clientId: 'company-b', clientSecret: 'company-b-secret', name: 'Company B' });
const t = await e2e('providers');
const text = async (selector) => (await t.page.locator(selector).allTextContents()).map(s => s.replace(/\s+/g, ' ').trim()).join(' | ');
const button = (name) => t.page.locator(`.oauth-login-submit[value="Login with ${name}"]`);
const path = () => new URL(t.page.url()).pathname;
const links = (login) => rails(`puts User.find_by_login('${login}').sso_identities.pluck(:issuer).join(' ')`);

async function signIn(company, address, who) {
  await t.anonymous();
  await t.go('/login');
  await button(company).click();
  await t.page.waitForURL(u => u.href.startsWith(address), { timeout: 15000 });
  await t.page.click(`#as-${who}`);
  await t.page.waitForURL(u => u.href.startsWith(t.BASE), { timeout: 15000 });
  await t.settle();
  t.check(`${who} at ${company}`);
  return loggedInAs(t.page);
}

try {
  rails(`SsoIdentity.delete_all; User.where(login: 'sso.newbie').destroy_all
    ['Company A', 'Company B'].each { |name| AuthSource.find_by(name: name) || AuthSourceLdap.create!(name: name, host: 'ldap.example.com', port: 389, attr_login: 'uid') }
    User.find_by_login('manager').update_columns(auth_source_id: AuthSource.find_by(name: 'Company A').id)`);
  configure({ oauth_provider_name: 'Company A', oauth_match_by_email: '1' });

  // a second one is only possible when the first one does not take every account
  await t.login('admin');
  await openProviders(t);
  await t.page.click('#content a.icon-add');
  await t.page.waitForSelector('#sso-provider-form');
  await t.settle();
  check(t, /Company A takes any account/.test(await text('#content .flash.warning')), 'says beforehand what to do first');
  await t.shot('new-any-taken', 'A second provider while the first one takes any account: the page says what to change first');
  await t.page.locator('#content h2 a').click();
  await t.page.locator('#sso-providers td.name a').click();
  await t.page.waitForSelector('#sso-provider-form');
  await t.page.selectOption('#sso_provider_accounts', { label: 'Company A' });
  await submitForm(t);
  check(t, /Company A/.test(await text('#sso-providers tbody td:nth-child(3)')), 'the first one has its own accounts');

  // the second one, with discovery
  await t.page.click('#content a.icon-add');
  await t.page.waitForSelector('#sso-provider-form');
  await t.page.selectOption('#oauth_discovery_provider', 'custom');
  await t.page.fill('#oauth_discovery_url', `${SECOND}/.well-known/openid-configuration`);
  await t.page.click('#oauth_discovery_button');
  await t.page.waitForSelector('#oauth_discovery_result.notice', { timeout: 15000 });
  await t.page.fill('#sso_provider_name', 'Company B');
  await t.page.fill('#sso_provider_client_id', 'company-b');
  await t.page.fill('#sso_provider_client_secret', 'company-b-secret');
  await t.page.selectOption('#sso_provider_accounts', { label: 'Company A' });
  await t.page.check('#sso_provider_auto_create');
  await t.page.check('#sso_provider_match_by_email');
  await submitForm(t);
  check(t, /Company A already has these accounts/.test(await text('#errorExplanation')), `accounts of another provider are refused (${await text('#errorExplanation')})`);
  check(t, (await t.page.inputValue('#sso_provider_client_id')) === 'company-b', 'what was filled in stays');
  await t.shot('new-refused', 'The accounts of the first provider are refused for the second one; what was filled in stays');
  await t.page.selectOption('#sso_provider_accounts', { label: 'Company B' });
  await t.page.fill('#sso_provider_client_secret', 'company-b-secret');
  await submitForm(t);
  check(t, path() === '/sso_providers' && (await t.page.locator('#flash_notice').count()) === 1, 'saved, back on the list');
  check(t, (await t.page.locator('#sso-providers tbody tr').count()) === 2 && (await t.page.locator('#errorExplanation').count()) === 0, 'both in the list, without problems');
  await t.shot('list', 'Both providers, each with its own accounts');

  // signing in
  await t.anonymous();
  await t.go('/login');
  check(t, (await t.page.locator('.oauth-login-submit').count()) === 2 && (await t.page.locator('#username').count()) === 1, 'two buttons above the password form');
  await t.shot('login-page', 'The login page with a button for each company');
  check(t, (await signIn('Company A', IDP, 'manager')) === 'manager', 'manager signs in at Company A');
  check(t, links('manager') === IDP, 'linked to the identity at Company A');
  check(t, (await signIn('Company B', SECOND, 'newbie')) === 'sso.newbie', 'a new account of Company B');
  check(t, rails(`puts User.find_by_login('sso.newbie').auth_source.name`) === 'Company B' && links('sso.newbie') === SECOND, 'with its own mode');
  await showAccount(t.page);
  await t.shot('signed-in-b', 'Signed in at Company B with an account of its own');

  // the same person, login and address at the other company
  for (const [company, address, who] of [['Company B', SECOND, 'manager'], ['Company B', SECOND, 'mailmatch'], ['Company A', IDP, 'newbie']]) {
    check(t, (await signIn(company, address, who)) === null && path() === '/login', `${who} of ${company} is refused`);
    check(t, /Authentication failed|already been taken/.test(await text('#flash_error')), `${who} of ${company}: ${await text('#flash_error')}`);
  }
  await t.shot('other-company-refused', 'The login of an account of Company B, at Company A: refused');
  check(t, links('manager') === IDP && links('sso.newbie') === SECOND && links('reporter') === '', 'no link has changed');

  // SSO-only: the choice has a page of its own
  rails(`Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '1', 'oauth_sso_only' => '1' }`);
  await t.anonymous();
  await t.go('/my/account');
  await t.page.waitForSelector('#oauth-login');
  check(t, (await t.page.locator('.oauth-login-submit').count()) === 2 && (await t.page.locator('input[type=password]').count()) === 0, 'a choice, no password');
  await t.shot('sso-only-choose', 'SSO-only mode with two providers: a page to choose where to sign in');
  await button('Company B').click();
  await t.page.waitForURL(u => u.href.startsWith(SECOND));
  await t.page.click('#as-newbie');
  await t.page.waitForURL(u => u.href.startsWith(t.BASE));
  await t.settle();
  check(t, path() === '/my/account' && (await loggedInAs(t.page)) === 'sso.newbie', `back on the page it started from (${t.page.url()})`);
  await t.anonymous();
  await t.page.setViewportSize({ width: 390, height: 844 });
  await t.go('/login');
  check(t, await t.page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth), 'fits on a phone');
  await t.shot('sso-only-choose-phone', 'The same page on a phone');

  // sudo mode, at the provider of the account
  rails(`Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '1', 'oauth_sso_only' => '0', 'oauth_sudo_max_age' => '5' }`);
  await signIn('Company B', SECOND, 'newbie');
  rails(`ActiveRecord::SessionStore::Session.find_each { |s| s.data['sudo_timestamp'] &&= 1; s.save! }`);
  await showAccount(t.page);
  await t.page.click('#account a.my-account');
  await t.page.waitForSelector('#my_account_form');
  await t.page.fill('#user_mail', 'nora@example.net');
  await t.page.click('#my_account_form input[type=submit]');
  await t.page.waitForSelector('#sso-sudo-submit');
  check(t, (await t.page.locator('#sso-sudo-submit').inputValue()) === 'Confirm with Company B', 'sudo mode: the provider of the account');
  await t.shot('sudo', 'Sudo mode of an account of Company B: the button goes to Company B');
  await t.page.click('#sso-sudo-submit');
  await t.page.waitForURL(u => u.href.startsWith(SECOND), { timeout: 15000 });
  await t.page.click('#as-newbie');
  await t.page.waitForURL(u => u.href.startsWith(t.BASE) && u.pathname !== '/oauth/callback', { timeout: 15000 });
  await t.settle();
  check(t, rails(`puts User.find_by_login('sso.newbie').mail`) === 'nora@example.net', 'confirmed and changed');

  // one company less
  await t.login('admin');
  await openProviders(t, 'Company B');
  await t.page.uncheck('#sso_provider_active');
  await submitForm(t);
  await t.shot('list-inactive', 'Company B is not active any more');
  await t.anonymous();
  await t.go('/login');
  check(t, (await t.page.locator('.oauth-login-submit').count()) === 1 && (await button('Company A').count()) === 1, 'only the button of Company A');

  await t.login('admin');
  await openProviders(t);
  t.page.once('dialog', dialog => dialog.dismiss());
  await t.page.locator('#sso-providers tbody tr').last().locator('a.icon-del').click();
  check(t, (await t.page.locator('#sso-providers tbody tr').count()) === 2, 'nothing goes when the question is dismissed');
  t.page.once('dialog', dialog => dialog.accept());
  await t.page.locator('#sso-providers tbody tr').last().locator('a.icon-del').click();
  await t.page.waitForFunction(() => document.querySelector('#sudo_password') || document.querySelectorAll('#sso-providers tbody tr').length === 1);
  await t.sudo();
  check(t, (await t.page.locator('#sso-providers tbody tr').count()) === 1 && (await t.page.locator('#flash_notice').count()) === 1, 'deleted');
  await t.shot('deleted', 'Company B is deleted');
  check(t, (await signIn('Company A', IDP, 'newbie')) === null, 'its accounts cannot sign in at Company A');
  check(t, links('sso.newbie') === SECOND, 'and keep the link that they had');

  // the last active one cannot go while passwords are off
  rails(`Setting.plugin_bless_this_redmine_sso = { 'oauth_enabled' => '1', 'oauth_sso_only' => '1' }`);
  rails(`User.find_by_login('manager').update_columns(admin: true)`);
  await t.anonymous();
  await t.page.goto(t.BASE + '/login');
  await t.page.waitForURL(u => u.href.startsWith(IDP), { timeout: 15000 });
  check(t, true, 'one provider: straight to it');
  await t.page.click('#as-manager');
  await t.page.waitForURL(u => u.href.startsWith(t.BASE));
  await t.settle();
  await openProviders(t, 'Company A');
  await t.page.uncheck('#sso_provider_active');
  await submitForm(t);
  check(t, /last active provider/.test(await text('#errorExplanation')), `the last one stays active (${await text('#errorExplanation')})`);
  await t.shot('last-one', 'SSO-only mode: the last active provider cannot be turned off');
} finally {
  rails(`User.find_by_login('manager').update_columns(admin: false, auth_source_id: nil); User.where(login: 'sso.newbie').destroy_all
    AuthSource.where(name: ['Company A', 'Company B']).destroy_all`);
  configure();
  await idp.close();
  await second.close();
  await t.done();
}
