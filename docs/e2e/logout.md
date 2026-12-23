# logout

Run 2026-12-23T08:41:22.761Z against http://127.0.0.1:3101.

| screenshot | user | URL | shows |
|---|---|---|---|
| ![](logout-get-logout-form.png) | anonymous | `/logout` | GET /logout shows core's confirmation form; the SSO user stays logged in |
| ![](logout-account-menu.png) | anonymous | `/my/page` | Account menu of the SSO user with "Sign out" |
| ![](logout-sign-out-redmine-only.png) | anonymous | `/` | Sign out with a provider logout URL configured: back on Redmine's home page as anonymous, the provider was not contacted |
| ![](logout-next-login-no-prompt.png) | anonymous | `http://127.0.0.1:3992/authorize?client_id=redmine-e2e&redirect_uri=http%3A%2F%2F127.0.0.1%3A3101%2Foauth%2Fcallback&scope=openid+email+profile&response_type=code&state=1193c4d1520d4b396ba3695a3df044d8&nonce=6a577b54b0f6617c31572dac326c0a14&code_challenge=2KwpkxmjQEg1cs8ThJjtmpCl00OLE--huZt2emh_xtk&code_challenge_method=S256` | Next SSO login after signing out: no prompt=login (outlined "(none)"), the provider session is reused |
| ![](logout-login-page-sso-logout-link.png) | anonymous | `/login` | Login page: the separate "SSO Logout" link (outlined) to the provider's logout URL, for whoever wants to end the provider session too |
| ![](logout-sso-logout-link-followed.png) | anonymous | `http://127.0.0.1:3992/logout` | Following "SSO Logout": the provider's logout page |
| ![](logout-no-logout-url.png) | anonymous | `/login` | No logout URL configured: no "SSO Logout" link on the login page |
