// "Only accounts with authentication mode": the choice on the settings page, and
// what it changes for a first SSO login. Another account with the same login is
// refused, an account with the mode is linked, a new account gets the mode and
// no password, and a linked account keeps working.
import { e2e } from '../../.codex/e2e/lib.mjs';
import { startIdp } from './_fake_idp.mjs';
import { configure, rails, ssoLogin, loggedInAs, check, showAccount } from './_sso.mjs';

const idp = await startIdp();
const t = await e2e('auth_source');
const select = () => t.page.locator('#settings_oauth_auth_source_id');
const mode = (login) => rails(`u = User.find_by_login('${login}'); puts u.auth_source ? u.auth_source.name : 'none'`);
const setMode = (login, name) => rails(`User.find_by_login('${login}').update_columns(auth_source_id: AuthSource.find_by(name: '${name}')&.id)`);
const text = async (selector) => (await t.page.locator(selector).count()) ? (await t.page.locator(selector).first().textContent()).trim() : '';
async function openSettings() {
  await t.page.locator('a[href$="/admin"]:visible').first().click();
  await t.page.click('#admin-menu a.bless-this-sso');
  await t.settle();
}

try {
  rails(`SsoIdentity.delete_all; User.find_by_login('sso.newbie')&.destroy
    ['Directory', 'Old directory'].each { |name| AuthSource.find_by(name: name) || AuthSourceLdap.create!(name: name, host: 'ldap.example.com', port: 389, attr_login: 'uid') }`);
  setMode('manager', '');
  configure();

  await t.login('admin');
  await openSettings();
  check(t, (await select().locator('option').allTextContents()).join() === 'Any account,Directory,Old directory', 'the modes to choose from');
  check(t, (await select().inputValue()) === '', 'any account by default');
  await select().selectOption({ label: 'Directory' });
  await t.page.locator('#content form input[type=submit]').last().click();
  await t.settle();
  await t.page.reload();
  check(t, (await select().locator('option:checked').textContent()) === 'Directory', 'still there after a reload');
  await t.shot('setting', 'The authentication mode is chosen under User Provisioning');

  await t.anonymous();
  await ssoLogin(t, 'manager');
  check(t, (await loggedInAs(t.page)) === null, 'an account without the mode is not linked');
  check(t, /Authentication failed/.test(await text('#flash_error')), `refused: message (${await text('#flash_error')})`);
  await t.shot('refused', 'An account with the same login and a password of its own: refused');

  setMode('manager', 'Directory');
  await ssoLogin(t, 'manager');
  check(t, (await loggedInAs(t.page)) === 'manager', 'an account with the mode is linked');
  setMode('manager', '');
  await t.anonymous();
  await ssoLogin(t, 'manager');
  check(t, (await loggedInAs(t.page)) === 'manager', 'a linked account keeps working without the mode');

  await t.anonymous();
  await ssoLogin(t, 'newbie');
  check(t, (await loggedInAs(t.page)) === 'sso.newbie', 'a new account is created');
  check(t, mode('sso.newbie') === 'Directory', 'the new account has the mode');
  check(t, rails(`puts User.find_by_login('sso.newbie').hashed_password.length`) === '0', 'the new account has no password');
  await showAccount(t.page);
  await t.page.click('#account a.my-account');
  await t.page.waitForSelector('#my_account_form');
  check(t, (await t.page.locator('#content a[href="/my/password"]').count()) === 0, 'no "Change password"');
  await t.shot('new-account', 'My account of the user that was created: no "Change password"');

  rails(`User.find_by_login('sso.newbie').destroy; AuthSource.find_by(name: 'Directory').destroy`);
  await t.login('admin');
  await openSettings();
  check(t, /no longer exists/.test(await text('#oauth_auth_source_warning')), 'warning about the deleted mode');
  await t.shot('deleted', 'The chosen mode was deleted: a warning, and the choice stays until another one is made');
  await t.anonymous();
  await ssoLogin(t, 'newbie');
  check(t, (await loggedInAs(t.page)) === null, 'nothing is created while the mode is gone');
} finally {
  setMode('manager', '');
  rails(`AuthSource.where(name: ['Directory', 'Old directory']).destroy_all`);
  configure();
  await idp.close();
  await t.done();
}
