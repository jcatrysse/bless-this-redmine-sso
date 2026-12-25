// "Confirm with <provider>" on core's sudo form: a user who only exists through
// SSO, and so has no Redmine password, confirms with a new sign-in at the
// provider, and the action that asked for it is completed. Refused: another
// person, a sign-in without or with an old auth_time, another nonce, Deny. The
// password stays an option; without a linked identity there is no button.
import { e2e } from '../../.codex/e2e/lib.mjs';
import { startIdp, IDP } from './_fake_idp.mjs';
import { configure, rails, ssoLogin, loggedInAs, check, showAccount } from './_sso.mjs';

const idp = await startIdp();
const t = await e2e('sudo_confirm');
const mail = (login) => rails(`puts User.find_by_login('${login}').mail`);
const text = async (selector) => (await t.page.locator(selector).count()) ? (await t.page.locator(selector).first().textContent()).trim() : '';
const asked = async () => (await t.page.locator('#sudo_password').count()) === 1;

// The sudo window (15 minutes) that the login opened has passed.
function endSudoMode() {
  rails(`ActiveRecord::SessionStore::Session.find_each { |s| s.data['sudo_timestamp'] &&= 1; s.save! }`);
}
async function openMyAccount() {
  await showAccount(t.page);
  await t.page.click('#account a.my-account');
  await t.page.waitForSelector('#my_account_form');
}
async function openSettings() {
  await t.page.locator('a[href$="/admin"]:visible').first().click();
  await t.page.click('#admin-menu a.settings');
  await t.settle();
}
async function changeMail(address) {
  await openMyAccount();
  await t.page.fill('#user_mail', address);
  await t.page.click('#my_account_form input[type=submit]');
  await t.settle();
}
// Presses the button and picks `who` (or #deny) at the provider.
async function confirmAs(who) {
  await t.page.click('#sso-sudo-submit');
  await t.page.waitForURL(u => u.href.startsWith(IDP), { timeout: 15000 });
  const request = { prompt: await text('#prompt'), maxAge: await text('#max-age'), url: t.page.url() };
  await t.page.click(who === 'deny' ? '#deny' : `#as-${who}`);
  await t.page.waitForURL(u => u.href.startsWith(t.BASE), { timeout: 15000 });
  await t.page.waitForURL(u => !(who === 'newbie' || who === 'admin') || u.pathname !== '/oauth/callback', { timeout: 15000 });
  await t.settle();
  return request;
}

try {
  rails(`SsoIdentity.delete_all; User.find_by_login('sso.newbie')&.destroy; User.find_by_login('admin').update_columns(status: 1)`);
  configure();
  await t.anonymous();
  await ssoLogin(t, 'newbie');
  check(t, (await loggedInAs(t.page)) === 'sso.newbie', 'signed in through SSO');

  // --- My account: another mail address
  endSudoMode();
  await changeMail('nora@example.net');
  check(t, await asked(), 'My account: asked to confirm');
  check(t, (await t.page.locator('#sso-sudo-submit').inputValue()) === 'Confirm with FakeIdP', 'button names the provider');
  check(t, mail('sso.newbie') === 'sso.newbie@example.net', 'nothing changed before the confirmation');
  await t.shot('button', 'Mail changed in My account after the sudo window has passed: the password form of core, and below it the button for who signs in at the provider');

  for (const [who, message, caption] of [
    ['namesake', /not linked to this Redmine user/, 'Signed in at the provider as somebody else: refused, with a button to try again'],
    ['noauthtime', /does not say when you signed in/, 'The provider sends no auth_time: refused, the message says what an administrator has to add'],
    ['longago', /too long ago/, 'The sign-in at the provider is an hour old: refused'],
    ['badnonce', /nonce/, null],
    ['deny', /<b>access_denied<\/b>/, null],
  ]) {
    await confirmAs(who);
    check(t, message.test(await text('#flash_error')), `${who}: message (${await text('#flash_error')})`);
    check(t, mail('sso.newbie') === 'sso.newbie@example.net', `${who}: nothing changed`);
    if (caption) await t.shot(`refused-${who}`, caption);
    await t.page.click('#sso-sudo-continue-submit');
    await t.settle();
    check(t, await asked(), `${who}: "Try again" asks to confirm again`);
  }

  const request = await confirmAs('newbie');
  check(t, request.prompt === 'login' && request.maxAge === '0', `the provider is asked for a new sign-in (${request.prompt}, ${request.maxAge})`);
  check(t, !request.url.includes('nora'), 'nothing about the action in the address');
  check(t, new URL(t.page.url()).pathname === '/my/account' && (await t.page.locator('#flash_notice').count()) === 1, `confirmed: back in My account (at ${t.page.url()})`);
  check(t, mail('sso.newbie') === 'nora@example.net', 'confirmed: mail changed');
  await t.shot('confirmed', 'Signed in again at the provider: the change is saved, core shows its own message in My account');
  await t.page.reload();
  check(t, (await t.page.inputValue('#user_mail')) === 'nora@example.net', 'still there after a reload');
  await changeMail('nora2@example.net');
  check(t, !(await asked()) && mail('sso.newbie') === 'nora2@example.net', 'sudo mode is on: not asked again');

  // --- a dialog: an additional mail address
  endSudoMode();
  await openMyAccount();
  await t.page.click('.contextual a[href*="email_addresses"]');
  await t.page.waitForSelector('#email_address_address');
  await t.page.fill('#email_address_address', 'nora.extra@example.net');
  await t.page.click('#new_email_address input[type=submit]');
  await t.page.waitForSelector('#sudo-modal #sso-sudo-submit');
  await t.shot('dialog', 'An additional mail address, added in a dialog: the button is in core\'s dialog too', { full: false });
  await confirmAs('newbie');
  check(t, /\/email_addresses$/.test(new URL(t.page.url()).pathname) && /nora\.extra@example\.net/.test(await text('table.email_addresses')), `dialog: address added (at ${t.page.url()})`);
  await t.shot('dialog-confirmed', 'After the confirmation: the page with the additional addresses, with the new one');

  // --- an administrator with a password: both ways
  await t.anonymous();
  await ssoLogin(t, 'admin');
  endSudoMode();
  await openSettings();
  check(t, await asked() && (await t.page.locator('#sso-sudo-submit').count()) === 1, 'admin: password and button');
  await t.sudo('Redmine7Test!');
  check(t, (await t.page.locator('#tab-content-general').count()) === 1, 'admin: the password still works');
  endSudoMode();
  await openSettings();
  await confirmAs('admin');
  check(t, (await t.page.locator('#tab-content-general').count()) === 1 && !(await asked()), `admin: settings open after the button (at ${t.page.url()})`);
  await t.shot('admin-settings', 'An administrator opened Administration > Settings and confirmed at the provider: the page that was asked for');

  // --- nobody else gets the button
  await t.login('reporter');
  endSudoMode();
  await changeMail('reporter.new@example.net');
  check(t, await asked() && (await t.page.locator('#sso-sudo-form').count()) === 0, 'no linked identity: only the password');
  await t.shot('not-linked', 'A user without a linked identity: core\'s form, no button');
  await t.anonymous();
  await ssoLogin(t, 'newbie');
  endSudoMode();
  configure({ oauth_enabled: '0' });
  await changeMail('nora3@example.net');
  check(t, await asked() && (await t.page.locator('#sso-sudo-form').count()) === 0, 'plugin off: only the password');
} finally {
  configure();
  await idp.close();
  await t.done();
}
