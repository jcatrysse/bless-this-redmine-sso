# smoke

Run 2026-12-29T09:36:01.562Z against http://127.0.0.1:3300.

| screenshot | user | URL | shows |
|---|---|---|---|
| ![](smoke-01.png) | admin | `/` | / (HTTP 200) |
| ![](smoke-02.png) | admin | `/projects/e2e-project` | /projects/e2e-project (HTTP 200) |
| ![](smoke-03.png) | admin | `/projects/e2e-project/issues` | /projects/e2e-project/issues (HTTP 200) |
| ![](smoke-04.png) | admin | `/issues/1` | /issues/1 (HTTP 200) |
| ![](smoke-05.png) | admin | `/projects/e2e-project/issues/new` | /projects/e2e-project/issues/new (HTTP 200) |
| ![](smoke-06.png) | admin | `/projects/e2e-project/settings` | /projects/e2e-project/settings (HTTP 200) |
| ![](smoke-07.png) | admin | `/my/page` | /my/page (HTTP 200) |
| ![](smoke-08.png) | admin | `/my/account` | /my/account (HTTP 200) |
| ![](smoke-09.png) | admin | `/admin` | /admin (HTTP 200) |
| ![](smoke-10.png) | admin | `/admin/plugins` | /admin/plugins (HTTP 200) |
| ![](smoke-11.png) | admin | `/settings/plugin/bless_this_redmine_sso` | /settings/plugin/bless_this_redmine_sso (HTTP 200) |
| ![](smoke-12.png) | admin | `chrome-error://chromewebdata/` | /oauth/sso/authorize (HTTP 0) |
| ![](smoke-13.png) | admin | `/` | /oauth/callback (HTTP 200) |
| ![](smoke-14.png) | admin | `/sso_providers` | /sso_providers (HTTP 200) |
| ![](smoke-15.png) | admin | `/sso_providers/new` | /sso_providers/new (HTTP 200) |
| ![](smoke-16.png) | admin | `/sso_providers/1/edit` | /sso_providers/1/edit (HTTP 404) |

## Problems

- /oauth/sso/authorize: HTTP 0
