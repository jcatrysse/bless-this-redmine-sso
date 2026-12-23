# sso_login

Run 2026-12-23T08:40:53.800Z against http://127.0.0.1:3100.

| screenshot | user | URL | shows |
|---|---|---|---|
| ![](sso_login-login-page.png) | anonymous | `/login?back_url=http%3A%2F%2F127.0.0.1%3A3100%2Fissues%2F1` | Login page with the "Login with FakeIdP" button above the password form |
| ![](sso_login-provider-page.png) | anonymous | `http://127.0.0.1:3991/authorize?client_id=redmine-e2e&redirect_uri=http%3A%2F%2F127.0.0.1%3A3100%2Foauth%2Fcallback&scope=openid+email+profile&response_type=code&state=15357dc11027803ee297cefb6184ccd2&nonce=20d8be67558ea965517e591983cc6926&code_challenge=Mtq9LftcDsldZLHCHgeN5PGKvmQWYn_vRpq0XZ0SBkE&code_challenge_method=S256` | At the provider: request from redmine-e2e with PKCE S256, no prompt |
| ![](sso_login-new-user-back-url.png) | anonymous | `/issues/1` | New user sso.newbie created and logged in, landed on /issues/1 (back_url) |
| ![](sso_login-new-user-admin-view.png) | admin | `/users/13/edit` | Admin view of the created user: name, e-mail, Employee ID E-1001, group SSO staff |
| ![](sso_login-existing-user-updated.png) | anonymous | `/my/page` | Existing user manager logged in through SSO; name now "Managed ByIdP" from the provider |
| ![](sso_login-renamed-keeps-account.png) | anonymous | `/my/page` | The provider now calls manager "manager.renamed": same identity, so still logged in as manager |
| ![](sso_login-other-identity-refused.png) | anonymous | `/login` | Another identity with the login manager: refused, the account belongs to the identity it is linked to |
| ![](sso_login-login-field-missing.png) | anonymous | `/login` | The user info has a display name but not the configured login field: refused, the message names the field |
| ![](sso_login-update-existing-off.png) | anonymous | `/my/page` | Update existing off: manager logged in, name stays "Manager E2E" |
| ![](sso_login-case-insensitive.png) | anonymous | `/my/page` | Provider sends MANAGER; case-insensitive matching logs in the existing manager |
| ![](sso_login-case-sensitive-refused.png) | anonymous | `/login` | Case-sensitive on: MANAGER is not manager, and creating it is refused (login taken) |
| ![](sso_login-auto-create-off-refused.png) | anonymous | `/login` | Auto-create off, login r.porter unknown, email matching off: refused with an error |
| ![](sso_login-unverified-email-refused.png) | anonymous | `/login` | Match by email on, but the provider does not say the address is verified: refused |
| ![](sso_login-match-by-email.png) | anonymous | `/my/page` | Match by email on: provider login r.porter, verified e-mail reporter@example.net, logged in as reporter |
| ![](sso_login-locked-refused.png) | anonymous | `/login` | A locked Redmine user is refused after a valid SSO login |
| ![](sso_login-invalid-claims-refused.png) | anonymous | `/login` | Claims that fail user validation (login "bad login!", e-mail "not-an-email"): errors shown, no user created |
| ![](sso_login-bad-signature-refused.png) | anonymous | `/login` | id_token signed with a key not in the JWKS: refused, no user created |
| ![](sso_login-badnonce-refused.png) | anonymous | `/login` | Refused: an id_token of another login attempt |
| ![](sso_login-otherinfo-refused.png) | anonymous | `/login` | Refused: user info that is not about the subject of the id_token |
| ![](sso_login-provider-error-escaped.png) | anonymous | `/login` | Provider answers error=<b>access_denied</b>: refused, the markup is shown as text, not rendered |
| ![](sso_login-forged-state-refused.png) | anonymous | `/login` | Callback with a state that is not in the session: refused |
