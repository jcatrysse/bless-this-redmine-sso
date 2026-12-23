# rake_tasks

Run 2026-12-23T08:44:42.511Z against http://127.0.0.1:3100.

| screenshot | user | URL | shows |
|---|---|---|---|
| ![](rake_tasks-after-configure.png) | anonymous | `/login` | After `rake configure` with discovery: SSO is on, the button carries the configured provider name |
| ![](rake_tasks-after-enable-sso-only.png) | anonymous | `http://127.0.0.1:3991/authorize?client_id=redmine-e2e&redirect_uri=http%3A%2F%2F127.0.0.1%3A3100%2Foauth%2Fcallback&scope=openid+email+profile&response_type=code&state=e7e56069b718a1dd171ce40aabf5ed86&nonce=4320f3d7f5975d101ff679d049ede777&code_challenge=us8UfR5iY5-lO3uinBrOpl3AAry2RSR5gGB4AwOQoi0&code_challenge_method=S256` | After `rake enable_sso_only`: /login goes straight to the provider |
| ![](rake_tasks-after-disable-sso-only.png) | anonymous | `/login` | After `rake disable_sso_only`: the password form is back next to the SSO button |
| ![](rake_tasks-after-disable.png) | anonymous | `/login` | After `rake disable`: no SSO button |
