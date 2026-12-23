# sso_only

Run 2026-12-23T08:41:33.999Z against http://127.0.0.1:3100.

| screenshot | user | URL | shows |
|---|---|---|---|
| ![](sso_only-disabled-no-button.png) | anonymous | `/login` | Plugin disabled: the login page is core only, no SSO button |
| ![](sso_only-disabled-authorize-refused.png) | anonymous | `/login` | Plugin disabled: /oauth/sso/authorize goes back to /login with "not configured" |
| ![](sso_only-not-configured.png) | anonymous | `/login` | Enabled but the token URL is empty: the button leads back to /login with an error |
| ![](sso_only-sso-only-redirect.png) | anonymous | `http://127.0.0.1:3991/authorize?client_id=redmine-e2e&redirect_uri=http%3A%2F%2F127.0.0.1%3A3100%2Foauth%2Fcallback&scope=openid+email+profile&response_type=code&state=57d6b1356995b678c146e239f331fa76&nonce=d9d7ad59cceed56594409b0a9e595103&code_challenge=UbURHCO9OUjibzZ0Or2KlP6lsy1pguHscQRa6dTS7lA&code_challenge_method=S256` | SSO-only: /login goes straight to the provider (no Redmine password form) |
| ![](sso_only-sso-only-back-url.png) | anonymous | `/projects/e2e-project` | SSO-only login as manager returns to the project page it started from |
| ![](sso_only-sso-only-refused.png) | anonymous | `/login` | SSO-only, locked user: the reason and a button to try again, no password form |
| ![](sso_only-sso-only-protected-page.png) | anonymous | `/my/account` | Anonymous on /my/account in SSO-only mode: provider, then back on /my/account as manager |
| ![](sso_only-recovery-sql-login.png) | anonymous | `/login` | After the documented recovery SQL: /login shows the password form again (no restart needed) |
| ![](sso_only-recovery-sql-settings.png) | admin | `/settings/plugin/bless_this_redmine_sso` | Settings after recovery: SSO enabled, SSO-only unchecked (stored as '0'), so saving keeps it off |
