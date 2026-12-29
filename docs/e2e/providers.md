# providers

Run 2026-12-29T10:04:55.990Z against http://127.0.0.1:3300.

| screenshot | user | URL | shows |
|---|---|---|---|
| ![](providers-new-any-taken.png) | admin | `/sso_providers/new` | A second provider while the first one takes any account: the page says what to change first |
| ![](providers-new-refused.png) | admin | `/sso_providers` | The accounts of the first provider are refused for the second one; what was filled in stays |
| ![](providers-list.png) | admin | `/sso_providers` | Both providers, each with its own accounts |
| ![](providers-login-page.png) | anonymous | `/login` | The login page with a button for each company |
| ![](providers-signed-in-b.png) | anonymous | `/my/page` | Signed in at Company B with an account of its own |
| ![](providers-other-company-refused.png) | anonymous | `/login` | The login of an account of Company B, at Company A: refused |
| ![](providers-sso-only-choose.png) | anonymous | `/login?back_url=http%3A%2F%2F127.0.0.1%3A3300%2Fmy%2Faccount` | SSO-only mode with two providers: a page to choose where to sign in |
| ![](providers-sso-only-choose-phone.png) | anonymous | `/login` | The same page on a phone |
| ![](providers-sudo.png) | anonymous | `/my/account` | Sudo mode of an account of Company B: the button goes to Company B |
| ![](providers-list-inactive.png) | admin | `/sso_providers` | Company B is not active any more |
| ![](providers-deleted.png) | admin | `/sso_providers` | Company B is deleted |
| ![](providers-last-one.png) | anonymous | `/sso_providers/163` | SSO-only mode: the last active provider cannot be turned off |
