# Changelog

## 1.0.0 - 2025-06-26
- Original version by Blessthis.software  
  Copyright (c) 2025 Blessthis.software
- Licensed under the MIT License (see LICENSE file for details).

## 2.0.0 - 2025-09-13
- Adapted and extended by Jan Catrysse  
  Copyright (c) 2025 Jan Catrysse
- Licensed under the MIT License (see LICENSE file for details).
- **BETA RELEASE:** due to the extensive refactoring this version still needs further testing.
   Don't use in production.

### Security
- Reactivate Redmine's authenticity_token protection.
- Implement PKCE support in OAuth flow.
- Add support for `id_token` / JWKS handling.
- Add timeouts and error handling for HTTP requests.

### OAuth Flow
- OAuth endpoints accessible without prior Redmine login or when login is disabled (authorize/callback skip `check_if_login_required`).
- Full OAuth `validate_flow` rake task to inspect code → token → userinfo and resolved mappings.
- Provider logout support with redirect via configurable Logout URL.

### User & Provisioning
- Configurable user mapping (login/email/first/last), presets (generic/microsoft/google), and mapping to User Custom Fields.
- Provisioning options: toggles for auto-create and update-existing; default group assignment for new users.
- MFA bypass option for SSO logins.
- Configurable login-or-email vs. login-only matching.
- Email matching/updates now case-insensitive via `EmailAddress`.
- Case-insensitive login matching to align with mixed-case SSO usernames, configurable via the admin UI and rake tasks.

### Localization & UI
- Localized UI and flash messages; new locales (en, nl, fr, de, es, it, pt).
- Login screen redesign.

### Tooling
- Automatic OAuth setup.
- Expanded rake suite: `enable|disable`, `enable_bypass_twofa|disable_bypass_twofa`, `validate_flow`.
- Added RSpec tests and GitHub Actions workflows for Redmine 5.1 and 6.0.

### Fixes
- Consistent boolean parsing (`1/true`).
- Minor fixes, updates, and refactoring

## Unreleased - Redmine 7 migration
- SSO entry point moved from `/oauth/authorize` (taken by core's OAuth2 provider on Redmine 6.1+) to `/oauth/sso/authorize`; the callback stays `/oauth/callback`.
- Logout: the provider logout applies on POST only (core shows a confirmation form on GET); after a Redmine logout the next SSO login sends `prompt=login`.
- Escape provider, id_token and validation messages in flash messages.
- Settings page: flags stored as `0` are shown unchecked (saving no longer re-enables SSO-only).
- SSO-only recovery SQL matches the YAML that Redmine stores.
- Case-sensitive login matching works on MySQL/MariaDB.
- Discovery reports timeouts, TLS and URL errors instead of failing with a 500.
- Admin menu icon on Redmine 6+.
- End-to-end scenarios against a fake OpenID provider (`test/e2e`).

- Several providers, each with its own app registration, accounts, mapping, provisioning, MFA bypass and logout URL. Run `redmine:plugins:migrate`: the present settings become the first provider, and logins keep working without a change at the provider.
  - Administration > BlessThis SSO is now the list of providers. What is the same for all of them stays in the plugin settings: SSO on or off, SSO-only mode and the maximum age of a confirmation.
  - The login page has a button per provider. In SSO-only mode with several active providers there is a page to choose one; with one, the login goes straight to it as before.
  - An account belongs to one provider: it has one linked identity, and every provider has accounts of its own. After a change of the expected issuer, linked accounts are refused until the old link is removed (README, Linked accounts).
  - The rake tasks take `PROVIDER=` (ID or name) and are about the first provider without it. In `config/configuration.yml` the client secret of the other providers has their ID after the key.
- A setting to link and create only accounts with one authentication mode. New accounts then get that mode and no Redmine password. Any account by default, as before.
- The sudo form has no password field for users whose authentication mode never accepts a password.
- A button "Confirm with" (name of the provider) where Redmine asks for the password again (sudo mode), for users with a linked identity: a new sign-in at the provider confirms the action. The provider has to send `auth_time` in the id_token; the setting "Maximum age of a confirmation" says how old it may be (5 minutes by default).

### Identity checks
Run `redmine:plugins:migrate`, then open the settings page: it lists the settings that have to be corrected before SSO logins work again.

- Accounts are linked to the identity at the provider (issuer and subject; tenant and object ID for Microsoft) in the new table `sso_identities`. Existing accounts are linked at their first SSO login; after that the link decides, not the login or address. `redmine:bless_this_sso:unlink LOGIN=...` removes a link.
- The user info has to be about the subject of the id_token.
- The login only comes from the configured login fields. `name` is no longer in the default list, nor in a saved list that is still the old default; the settings page warns when a login field holds a name.
- The expected issuer is required; for Microsoft it has to contain the ID of one tenant.
- The id_token needs `exp`, `sub` and the nonce of the login attempt. With a JWKS URL only RS256 is accepted.
- Matching by email needs `email_verified` from the provider.
- Logins and addresses that differ only in an accent are not the same on MySQL/MariaDB either.
- Token, JWKS, user info and discovery URLs need https, except on localhost.
- A locked account is refused before anything is updated.
- With "Bypass Redmine MFA" off, Redmine asks for the two-factor code after an SSO login; nothing changes on the account before the code is right.
- The client secret is not shown in the settings any more, and can be set in `config/configuration.yml` (`bless_this_sso_client_secret`).
- SSO-only mode shows why a login was refused instead of returning to the provider.
- New installations: PKCE is on, auto-create is off. Saved settings are not changed.
- Requires jwt 3.2.0 or later.
