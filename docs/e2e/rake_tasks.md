# rake_tasks

Run 2026-12-29T09:42:25.490Z against http://127.0.0.1:3300.

| screenshot | user | URL | shows |
|---|---|---|---|
| ![](rake_tasks-after-configure.png) | anonymous | `/login` | After `rake configure` with discovery: SSO is on, the button carries the configured provider name |
| ![](rake_tasks-after-enable-sso-only.png) | anonymous | `http://127.0.0.1:3991/authorize?client_id=redmine-e2e&redirect_uri=http%3A%2F%2F127.0.0.1%3A3300%2Foauth%2Fcallback&scope=openid+email+profile&response_type=code&state=ddb0b35adde0c0859de91c32f16521ef&nonce=c358531249a8bbd592a4b83c86eedf91&code_challenge=3IVvGdCuRxoKozgl7stlgoIqk5kC3SVEFS9f4rMJGZI&code_challenge_method=S256` | After `rake enable_sso_only`: /login goes straight to the provider |
| ![](rake_tasks-after-disable-sso-only.png) | anonymous | `/login` | After `rake disable_sso_only`: the password form is back next to the SSO button |
| ![](rake_tasks-after-disable.png) | anonymous | `/login` | After `rake disable`: no SSO button |
| ![](rake_tasks-second-provider.png) | anonymous | `/login` | After `rake configure PROVIDER=Second`: a button for each provider |
