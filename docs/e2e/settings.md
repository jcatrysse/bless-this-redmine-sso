# settings

Run 2026-12-29T09:43:03.133Z against http://127.0.0.1:3300.

| screenshot | user | URL | shows |
|---|---|---|---|
| ![](settings-admin-menu.png) | admin | `/admin` | Administration menu: "BlessThis SSO" with the user icon like the core entries |
| ![](settings-list.png) | admin | `/sso_providers` | Administration » BlessThis SSO: the providers, with a notice that SSO is off |
| ![](settings-page.png) | admin | `/settings/plugin/bless_this_redmine_sso` | Plugin settings page as admin |
| ![](settings-sso-only-warning.png) | admin | `/settings/plugin/bless_this_redmine_sso` | Ticking SSO-only shows the lock-out warning with the recovery commands |
| ![](settings-provider.png) | admin | `/sso_providers/98/edit` | The form of the provider |
| ![](settings-mapping-preset.png) | admin | `/sso_providers/98/edit` | Choosing the Microsoft preset fills login/email/name claims (userPrincipalName, mail, givenName, sn) |
| ![](settings-discovery-failure.png) | admin | `/sso_providers/98/edit` | Discovery against a URL that answers 404: an error under the button, no field changed |
| ![](settings-discovery-success.png) | admin | `/sso_providers/98/edit` | Discovery from the provider's openid-configuration fills endpoints, issuer and JWKS URL |
| ![](settings-saved.png) | admin | `/sso_providers` | Saved after the sudo password: notice shown, values from discovery stored |
| ![](settings-login-button-after-save.png) | anonymous | `/login` | Login page after saving: the button carries the saved provider name |
| ![](settings-secret-not-shown.png) | admin | `/sso_providers/98/edit` | The stored client secret is not shown; the hint says that leaving the field empty keeps it |
| ![](settings-login-field-warning.png) | admin | `/sso_providers/98/edit` | A name as login field is saved as chosen; the page warns that a name is not unique |
| ![](settings-problems-listed.png) | admin | `/sso_providers` | The list, saved with a Microsoft issuer for every tenant and a token URL without https: the page says what to correct |
| ![](settings-refused-manager.png) | manager | `/settings/plugin/bless_this_redmine_sso` | manager (not admin): the settings and the providers answer 403, and POST /oauth/discover answers 403 |
| ![](settings-refused-reporter.png) | reporter | `/settings/plugin/bless_this_redmine_sso` | reporter (not admin): the settings and the providers answer 403, and POST /oauth/discover answers 403 |
| ![](settings-refused-outsider.png) | outsider | `/settings/plugin/bless_this_redmine_sso` | outsider (not admin): the settings and the providers answer 403, and POST /oauth/discover answers 403 |
| ![](settings-refused-anonymous.png) | anonymous | `/login?back_url=http%3A%2F%2F127.0.0.1%3A3300%2Fsettings%2Fplugin%2Fbless_this_redmine_sso` | Anonymous: the settings page sends to /login; POST /oauth/discover is refused |
