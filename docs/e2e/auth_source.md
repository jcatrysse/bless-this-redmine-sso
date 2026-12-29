# auth_source

Run 2026-12-29T09:37:06.738Z against http://127.0.0.1:3300.

| screenshot | user | URL | shows |
|---|---|---|---|
| ![](auth_source-setting.png) | admin | `/sso_providers/84/edit` | The authentication mode is chosen under User Provisioning |
| ![](auth_source-refused.png) | anonymous | `/login` | An account with the same login and a password of its own: refused |
| ![](auth_source-new-account.png) | anonymous | `/my/account` | My account of the user that was created: no "Change password" |
| ![](auth_source-deleted.png) | admin | `/sso_providers/84/edit` | The chosen mode was deleted: a warning, and the choice stays until another one is made |
