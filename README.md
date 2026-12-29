# Bless This Redmine SSO Plugin

A comprehensive OAuth/OpenID Connect SSO plugin for Redmine that supports any OAuth 2.0 provider by BlessThis.software.

## Features

- **Universal OAuth Support**: Works with any OAuth 2.0/OpenID Connect provider
- **Several Providers**: Each with its own app registration, accounts and login button, see [Several providers](#several-providers)
- **Flexible Authentication**: Optional SSO-only mode or hybrid with username/password
- **User Provisioning**: Automatic user creation from OAuth provider data
- **Admin Configuration**: Easy setup through Redmine's admin interface
- **Security Features**: Signed ID token bound to the login attempt (issuer, audience, nonce, expiry), PKCE, endpoints over https only
- **Linked Accounts**: An account belongs to one identity at the provider, whatever its login or address becomes
- **Confirming sensitive actions**: Where Redmine asks for the password again, a new sign-in at the provider does as well
- **MFA Bypass**: SSO logins skip Redmine's MFA prompts (configurable)
- **Provider Examples**: Pre-configured examples for popular providers

## Installation

1. Copy the plugin to your Redmine plugins directory:
   ```bash
   cd /path/to/redmine/plugins
   git clone https://github.com/murich/bless-this-redmine-sso.git bless_this_redmine_sso
   ```

2. Install plugin dependencies (if any):
   ```bash
   bundle install
   ```

3. Run plugin migrations:
   ```bash
   bundle exec rake redmine:plugins:migrate RAILS_ENV=production
   ```

4. Restart your Redmine instance

## Configuration

### Web Interface
1. Go to **Administration → BlessThis SSO** and choose **New OAuth provider**, or open the one that is there

2. *(Optional)* Use the **Quick Setup** wizard to fetch OpenID Connect metadata automatically:
   - Pick a provider template (Google, Microsoft Entra ID, Casdoor, or Custom).
   - Enter any provider-specific inputs that appear (e.g., Microsoft tenant ID or Casdoor base URL).
   - Adjust the discovery URL if needed and click **Load from discovery**. Successful requests fill in the endpoints, scope, and mapping preset; warnings highlight fields you may still need to complete manually.

3. Review or adjust the provider settings below the wizard:
   - **Provider Name**: Display name for your OAuth provider
   - **Client (application) ID**: OAuth application client identifier (called "Application (client) ID" in Microsoft Azure AD)
   - **Client Secret**: OAuth application client secret. A stored secret is not shown; leave the field empty to keep it. It can also come from [`config/configuration.yml`](#client-secret-in-configurationyml)
   - **Authorization URL**: OAuth authorization endpoint
   - **Token URL**: OAuth token exchange endpoint (https, except on localhost)
   - **User Info URL**: Endpoint to retrieve user information (https, except on localhost)
   - **Scope**: OAuth scopes (e.g., "openid email profile")
   - **Expected issuer**: OpenID Connect issuer URL that must match the `id_token`. Required. For Microsoft it contains the ID of your own tenant
   - **Expected client ID**: Optional audience override for the `id_token` (defaults to the OAuth client ID)
   - **JWKS URL**: Public JSON Web Key Set endpoint required to validate RS256-signed ID tokens (https, except on localhost)
   - **Redirect URI**: Leave empty to auto-generate

   Any custom fields defined for Redmine users will appear below with a field to map OAuth keys. Provide a comma-separated list of keys for each custom field; leave blank to ignore it.
    - **Auto-create Users**: Automatically create Redmine accounts for new OAuth logins (disabled by default)
    - **Update Existing Users**: Synchronize name, email, and mapped custom fields on each OAuth login (enabled by default)
    - **Match Users by Email**: Allow linking to existing accounts when emails match but logins differ (disabled by default). Only the address in the `email` claim counts, and only when the provider sends `email_verified: true`
    - **Case-insensitive Login Matching**: Treat OAuth usernames as matching existing logins even when casing differs (enabled by default; disable to require an exact match)
    - **Accounts of this provider**: Which accounts can be linked and created (any account by default), see [Accounts of a provider](#accounts-of-a-provider)
    - **Bypass Redmine MFA**: Skip Redmine's two-factor authentication for SSO logins, see [Two-Factor Authentication](#two-factor-authentication)
    - **Default Group IDs**: Comma-separated list of group IDs added to new users
    - **Logout URL**: Optional provider logout endpoint, offered as an "SSO Logout" link on the login page (signing out of Redmine does not end the provider session)

4. Turn SSO on under **Settings**, at the top of the list of providers. What is the same for all providers is there: SSO on or off, "SSO-Only Mode" to disable username/password login, and the maximum age of a confirmation

### Command Line Interface
Run all tasks with `bundle exec rake` from your Redmine directory. The `redmine:bless_this_sso:configure` task accepts environment variables so you can script repeatable setups.

#### Automatic configuration with discovery

`redmine:bless_this_sso:configure` can preload OAuth endpoints in the same way as the admin wizard. Provide a provider template and any required hints, then run the task:

```bash
# Google Workspace (loads public Google metadata)
bundle exec rake redmine:bless_this_sso:configure \
  OAUTH_PROVIDER=google \
  OAUTH_CLIENT_ID=your-client-id \
  OAUTH_CLIENT_SECRET=your-client-secret

# Microsoft Entra ID / Azure AD (replace the tenant ID with yours)
bundle exec rake redmine:bless_this_sso:configure \
  OAUTH_PROVIDER=microsoft \
  OAUTH_MICROSOFT_TENANT=580db9c2-c9b5-4666-9ca4-3f389ee311fc \
  OAUTH_CLIENT_ID=your-client-id \
  OAUTH_CLIENT_SECRET=your-client-secret

# Casdoor (base URL can be a hostname or full https:// origin)
bundle exec rake redmine:bless_this_sso:configure \
  OAUTH_PROVIDER=casdoor \
  OAUTH_CASDOOR_BASE_URL=https://door.casdoor.com \
  OAUTH_CLIENT_ID=your-client-id \
  OAUTH_CLIENT_SECRET=your-client-secret

# Custom OpenID provider
bundle exec rake redmine:bless_this_sso:configure \
  OAUTH_DISCOVERY_URL=https://id.example.com/.well-known/openid-configuration \
  OAUTH_CLIENT_ID=your-client-id \
  OAUTH_CLIENT_SECRET=your-client-secret
```

Discovery options:

- `OAUTH_PROVIDER` - choose `google`, `microsoft`, or `casdoor` to use the built-in presets (`custom` or empty skips discovery).
- `OAUTH_TENANT` / `OAUTH_MICROSOFT_TENANT` - your Microsoft tenant, as ID or domain. Discovery turns a domain into the ID; `common`, `organizations` and `consumers` are refused because they stand for every tenant.
- `OAUTH_BASE_URL` / `OAUTH_CASDOOR_BASE_URL` - Casdoor base URL (e.g. `door.casdoor.com` or `https://door.example.com`).
- `OAUTH_DISCOVERY_URL` - override the well-known metadata endpoint for any provider.

When discovery succeeds the task prints the URL it queried, applies the returned authorization/token/userinfo/JWKS endpoints, fills the scope and recommended mapping preset, and echoes any missing optional fields as warnings. You can override the discovered values in the same command by appending other `OAUTH_*` variables.

After configuration you can enable SSO-only mode or tweak behaviour with the management tasks shown below. Running `configure` again will overwrite the previous settings of that provider, so include all overrides you care about each time.

#### Which provider

A task is about the first provider. Add `PROVIDER=` with an ID (the number in the address of its page) or a name for another one; `configure` with a new name adds that provider:

```bash
bundle exec rake redmine:bless_this_sso:configure PROVIDER="Company B" \
  OAUTH_PROVIDER=microsoft \
  OAUTH_MICROSOFT_TENANT=580db9c2-c9b5-4666-9ca4-3f389ee311fc \
  OAUTH_CLIENT_ID=your-client-id \
  OAUTH_CLIENT_SECRET=your-client-secret \
  OAUTH_AUTH_SOURCE_ID=4
bundle exec rake redmine:bless_this_sso:disable PROVIDER="Company B"
```

`enable` and `disable` without `PROVIDER` turn SSO on or off for all providers, with it only that provider. `configure` without `PROVIDER` also turns SSO on and SSO-only mode off, as it always did; with it, those settings stay as they are.

## Testing

From the root of your Redmine installation, run the plugin's automated test suite with:

```bash
RAILS_ENV=test bundle exec rspec plugins/bless_this_redmine_sso
```

All specs live inside the plugin's `spec/` directory and require the Rails test environment.

#### Manual overrides and provisioning flags

- `OAUTH_SCOPE` - requested scopes (defaults to `openid email profile` when discovery does not specify any).
- `OAUTH_FIELD_PRESET` - mapping preset (`generic`, `microsoft`, `google`, `casdoor`).
- `OAUTH_LOGIN_FIELD`, `OAUTH_EMAIL_FIELD`, `OAUTH_FIRSTNAME_FIELD`, `OAUTH_LASTNAME_FIELD` - override user attribute mappings.
- `OAUTH_AUTO_CREATE`, `OAUTH_UPDATE_EXISTING`, `OAUTH_MATCH_BY_EMAIL`, `OAUTH_BYPASS_TWOFA`, `OAUTH_PKCE` - set to `1` or `0` to toggle provisioning options.
- `OAUTH_SUDO_MAX_AGE` - how many minutes ago the sign-in to confirm sudo mode may be (1 to 60, default 5).
- `OAUTH_CASE_INSENSITIVE_LOGIN` - set to `1` (default) or `0` to control case-insensitive login matching.
- `OAUTH_DEFAULT_GROUPS` - comma-separated Redmine group IDs assigned to new users.
- `OAUTH_AUTH_SOURCE_ID` - the [accounts of the provider](#accounts-of-a-provider): the ID of an authentication mode (the number in the address of its page), `internal`, `own` or `any`. When it is not given: any account for the only provider; with more providers, what was set before, or `own` for a new one.
- `OAUTH_REDIRECT_URI` - force a specific callback URL (leave blank to auto-generate).
- `OAUTH_EXPECTED_ISSUER` (required; discovery fills it), `OAUTH_EXPECTED_CLIENT_ID`, `OAUTH_JWKS_URL` - ID token validation.
- `OAUTH_AUTHORIZE_URL`, `OAUTH_TOKEN_URL`, `OAUTH_USERINFO_URL`, `OAUTH_LOGOUT_URL` - explicit endpoint overrides that replace discovery results.

#### Management tasks

```bash
# Check current status and the saved endpoints
bundle exec rake redmine:bless_this_sso:status

# Enable/disable OAuth SSO
bundle exec rake redmine:bless_this_sso:enable
bundle exec rake redmine:bless_this_sso:disable

# Toggle login behaviour
bundle exec rake redmine:bless_this_sso:enable_sso_only
bundle exec rake redmine:bless_this_sso:disable_sso_only

# Adjust account matching and MFA bypass
bundle exec rake redmine:bless_this_sso:enable_match_by_email
bundle exec rake redmine:bless_this_sso:disable_match_by_email
bundle exec rake redmine:bless_this_sso:enable_case_insensitive_login
bundle exec rake redmine:bless_this_sso:disable_case_insensitive_login
bundle exec rake redmine:bless_this_sso:enable_bypass_twofa
bundle exec rake redmine:bless_this_sso:disable_bypass_twofa

# PKCE (on by default for new installations)
bundle exec rake redmine:bless_this_sso:enable_pkce
bundle exec rake redmine:bless_this_sso:disable_pkce

# Remove the link between an account and its identity at the provider
bundle exec rake redmine:bless_this_sso:unlink LOGIN=jsmith

# Basic validation helpers
bundle exec rake redmine:bless_this_sso:test
bundle exec rake redmine:bless_this_sso:validate_flow
# After visiting the authorize URL, rerun with:
bundle exec rake redmine:bless_this_sso:validate_flow OAUTH_CODE=the-code-from-your-redirect

# Reset settings or list available tasks
bundle exec rake redmine:bless_this_sso:reset
bundle exec rake redmine:bless_this_sso:help
```

`validate_flow` walks through the full authorization code exchange. The `/oauth/sso/authorize` and `/oauth/callback` routes stay accessible even when OAuth SSO is disabled; without a valid configuration they simply redirect back to the standard login form so you can recover safely. The redirect URI defaults to `http://localhost`; register it with your provider and expect the final redirect page to fail to load locally-that is normal because the task only needs the `code` parameter.

### ID Token Validation

The provider has to return an `id_token`. The plugin verifies the signature and the OpenID Connect claims using the [`jwt`](https://github.com/jwt/ruby-jwt) library. HMAC-signed tokens (`HS256`, `HS384`, `HS512`) are validated with the configured OAuth client secret, while RSA-signed tokens (`RS256`) are checked against the public keys served by the **JWKS URL** (or `OAUTH_JWKS_URL`) setting. With a **JWKS URL** configured, only `RS256` is accepted.

The claims are checked as follows:

- `iss` equals the **Expected issuer** (`OAUTH_EXPECTED_ISSUER`), which is required.
- `aud` equals the **Expected client ID** (`OAUTH_EXPECTED_CLIENT_ID`), or the client ID when that is empty.
- `exp` and `sub` are present and the token has not expired.
- `nonce` is the one of this login attempt.
- For Microsoft, `tid` is the tenant in the expected issuer and `oid` is present.
- The user info is about the same `sub` (or, where the endpoint calls it `id`, the same `id`) as the `id_token`.

If any validation step fails, the login is aborted and the user is shown an error describing the validation issue.

## Supported Providers

### Casdoor
```
Authorization URL: http://localhost:8082/login/oauth/authorize
Token URL: http://localhost:8082/api/login/oauth/access_token
Expected issuer: http://localhost:8082
JWKS URL: http://localhost:8082/.well-known/jwks
User Info URL: http://localhost:8082/api/userinfo
Logout URL (optional): http://localhost:8082/logout
Expected client ID: redmine-client-id
Scope: openid email profile
```

### Google OAuth
```
Authorization URL: https://accounts.google.com/o/oauth2/v2/auth
Token URL: https://oauth2.googleapis.com/token
Expected issuer: https://accounts.google.com
JWKS URL: https://www.googleapis.com/oauth2/v3/certs
User Info URL: https://openidconnect.googleapis.com/v1/userinfo
Logout URL (optional): https://accounts.google.com/logout
Expected client ID: your-google-client-id
Scope: openid email profile
```

### Microsoft Azure AD
```
Authorization URL: https://login.microsoftonline.com/{tenant}/oauth2/v2.0/authorize
Token URL: https://login.microsoftonline.com/{tenant}/oauth2/v2.0/token
Expected issuer: https://login.microsoftonline.com/{tenant}/v2.0
JWKS URL: https://login.microsoftonline.com/{tenant}/discovery/v2.0/keys
User Info URL: https://graph.microsoft.com/v1.0/me
Logout URL (optional): https://login.microsoftonline.com/{tenant}/oauth2/v2.0/logout
Expected client ID: your-azure-client-id
Scope: openid email profile User.Read
```

> Replace `{tenant}` with the ID (GUID) of your own tenant. `common`, `organizations` and `consumers` stand for accounts of every tenant and are refused as expected issuer; register the application as single tenant. The Graph URL returns `userPrincipalName`, which the Microsoft mapping uses as login; `https://graph.microsoft.com/oidc/userinfo` does not.

Microsoft Azure AD requires the `User.Read` scope and administrator consent in the app registration so the plugin can access user information.

## SSO-Only Mode

When enabled, SSO-Only mode will:
- Redirect all login attempts to your OAuth provider, or show a page to choose one when several are active
- Disable the username/password login form
- Show a warning about database recovery if OAuth fails

The last active provider cannot be deleted or made inactive while SSO-Only mode is on.

**Important**: If you can't log in through OAuth, disable SSO-only mode via rake command:
```bash
rake redmine:bless_this_sso:disable_sso_only
```

Or via database if rake is unavailable:
```sql
UPDATE settings SET value = REPLACE(value, 'oauth_sso_only: ''1''', 'oauth_sso_only: ''0'''), updated_on = CURRENT_TIMESTAMP WHERE name = 'plugin_bless_this_redmine_sso';
```

## Passwords of SSO users

A user who has signed in through SSO once keeps their password at the provider. From then on
Redmine offers no local password management for that account, the same way it treats LDAP
users: no "Change password" link, `/my/password` and the lost-password mail are refused. The
mark is stored in the user's preferences (no custom field). Administrators can still set a
password in Administration > Users, and turning OAuth SSO off lifts the block. To remove the
mark from one account:

```bash
bundle exec rails runner -e production "u = User.find_by_login('jdoe'); u.pref[:bless_this_sso_user] = nil; u.pref.save"
```

A successful SSO login also starts Redmine's sudo mode, so SSO users can open administration
pages that ask for the password. When the sudo window has expired, they can confirm at the
provider, see below.

## Confirming at the provider (sudo mode)

Redmine asks for the password again before sensitive actions (`sudo_mode` in
`config/configuration.yml`, on by default). A user whose account is linked to an identity at the
provider that is active also gets the button **Confirm with** (name of the provider) there: it asks the provider for a new
sign-in, and when that is done the action continues, as after the right password. The password
stays an option for who has one.

The confirmation counts only when the `id_token` passes the checks above, is about the identity
that is linked to the signed-in user, and has an `auth_time` of at most **Maximum age of a
confirmation** minutes ago (1 to 60, default 5). Nothing else changes: no login, no link, no
profile update.

A user whose authentication mode never accepts a password sees only the button, without the
password field. When the provider cannot confirm for that user, the page says to sign out and in
again. A plugin says this about its mode with a method `sso_only?` that returns true.

- The provider has to send `auth_time`. For Microsoft, add it in the app registration under
  Token configuration > Add optional claim > ID > `auth_time`. Without it the confirmation is
  refused, with a message that says so. The same goes for other providers; they also have to
  accept `prompt=login`.
- The redirect URI is the one of the login, so nothing has to be registered.
- The action waits encrypted in the session while the user is at the provider, for 15 minutes at
  most. A very large form does not fit, mostly where sessions are kept in a cookie; signing out
  and in again through SSO then starts sudo mode.

## Two-Factor Authentication

With **Bypass Redmine MFA** on (the default, set per provider), an SSO login does not ask for Redmine's own two-factor authentication: leave it on when the provider already asks for a second factor. With the option off, a user who has two-factor authentication in Redmine gets Redmine's page for the code after the SSO login and is signed in only with a valid code, as after a password login; the link and the profile are also taken over only then (custom fields only when they are short enough to keep until the code); where Redmine requires it and the user has none, Redmine asks to activate it. To switch it off, use the page of the provider or run `rake redmine:bless_this_sso:disable_bypass_twofa` (or set `OAUTH_BYPASS_TWOFA=0` when using the `configure` task).

## Logout Flow

When a user signs out of Redmine, only the Redmine session ends; the session with the OAuth
provider stays, so the next SSO login goes through without asking for credentials again.

If a **Logout URL** is configured, the login page shows an extra **SSO Logout** link to it, for
users who also want to end their session with the provider. With several providers the link has the
name of the provider.

## Several providers

For companies with a tenant of their own: every provider has its own app registration (client ID,
secret, endpoints, expected issuer), mapping, provisioning, MFA bypass and logout URL, and a button
**Login with** (its name) on the login page. The redirect URI is the same for all of them.

An account belongs to one provider. Somebody with an account in two tenants gets two accounts in
Redmine:

- the **Expected issuer** is different for every provider, and tells which linked accounts it has;
- so are the **Accounts of this provider**. Before a second provider can be added, the first one has
  to say which accounts it takes, instead of any account;
- an identity of one provider never links to or signs in with an account of another, whatever its
  login or address is;
- when a provider is made inactive or deleted, its accounts cannot sign in through SSO any more, at
  another provider neither. An administrator can remove the link (see below) and move the account to
  the authentication mode of the other provider.

Logins and mail addresses are unique in Redmine. When a provider creates an account with a login or
address that another account already has, it is refused; give one of them another one.

## Linked accounts

At the first SSO login the account is looked up by login (or by verified email, when that option
is on) and linked to the identity in the `id_token`: the issuer and the `sub`, or for Microsoft
the tenant and the object ID (`oid`), which is the same for every application of the tenant. From
then on the link decides:

- a user whose login or address changes at the provider keeps the same Redmine account;
- another identity with the same login or address is refused, also when auto-create is on.

Existing accounts, administrators included, are linked the same way at their first SSO login after
the update. Every new link is one line in the Redmine log, `SSO user linked: ...` or
`SSO admin linked: ...`, so the links of administrators are easy to review.

To let an account link again, for example when somebody got a new account at the provider, remove
the old link; the next SSO login with that login makes the new one:

```bash
bundle exec rake redmine:bless_this_sso:unlink LOGIN=jsmith RAILS_ENV=production
```

An account has one link, and it belongs to one issuer. After a change of the **Expected issuer** the
accounts that were linked are refused, because the new issuer can be another company. When it is the
same one, remove the old links and every account is linked again at its next login:

```bash
bundle exec rails runner -e production "puts SsoIdentity.where(issuer: 'https://old.example.com').delete_all"
```

Without that, the old links count again when the old issuer comes back. Deleting a user deletes the link.

## Accounts of a provider

By default a first SSO login can be linked to any account with the same login (or verified email),
also to an account with a password of its own that was made on purpose. **Accounts of this provider**
limits that:

- **Any account**: only possible when it is the only provider;
- **Accounts without an authentication mode**: the accounts with a password in Redmine;
- **Only accounts that it creates**: a first login is never linked to an existing account;
- an **authentication mode**: only the accounts with that mode.

With an authentication mode:

- only accounts with that mode are linked; another account with the same login is refused, and the
  Redmine log says why;
- an account made by **Auto-create Users** gets that mode and no Redmine password, so there is no
  "Change password" and no lost-password mail for it either;
- an account that is linked already keeps working, unless it has the mode of another provider.

When the mode is deleted, nothing is linked or created until another one is chosen.

### Together with a plugin that creates and updates the users

When another plugin creates the users from the directory, choose its authentication mode here, and:

- turn **Auto-create Users** off, so that only the users of the directory sync get an account;
- turn **Update Existing Users** off, so that name and email come from one place;
- give the groups in the other plugin. The **Default Group IDs** are only given to an account that
  this plugin creates, once, at that moment: never to an account that is linked, and never taken
  away. Do not list a group here that the other plugin manages, because it takes everyone out who
  is not a member in the directory.

## Client secret in configuration.yml

The client secret can be kept out of the database, in Redmine's `config/configuration.yml`:

```yaml
production:
  bless_this_sso_client_secret: your-client-secret
  bless_this_sso_client_secret_2: the-client-secret-of-provider-2
```

The key without a number is for the provider with ID 1, where the settings of earlier versions go.
The others have their ID after it, the number in the address of their page.

It then goes before the value of the provider, and its page shows that it is set there. A secret
that was saved before stays in the database: make a new secret at the provider
for the file, and withdraw the old one.

## User Mapping

The plugin maps OAuth user data to Redmine fields using configurable lists of JSON keys. For every provider you can define comma-separated lists for each field; the first non-blank value found in the user info response is used. When none of the login fields is in the response, the login of an account that is not linked yet is refused. You can use any key as login field, for example `preferred_username`, `userPrincipalName`, `upn`, `email`, `sub` or a key of your own provider.

The login field only counts at the first SSO login, when an account gets linked (see [Linked accounts](#linked-accounts)). Choose one that is unique and that users cannot change themselves. A display name such as `name` is neither: someone could get the account of somebody else at that first login, and the page of the provider warns about it. Use `email` only when the provider verifies the addresses.

A preset dropdown is available to load default mappings for common providers (Generic OpenID, Microsoft Azure AD, Google, Casdoor). After selecting a preset you can still adjust the fields manually. To see which keys your provider returns and how they resolve, run `rake redmine:bless_this_sso:validate_flow`.

These are the defaults:

- **Login Field(s)** - `preferred_username,sub,login,userPrincipalName`
- **Email Field(s)** - `email,mail,userPrincipalName`
- **First Name Field(s)** - `given_name,firstName,first_name,givenName`
- **Last Name Field(s)** - `family_name,lastName,last_name,sn`

For each custom field on the Redmine user object an additional setting appears. Enter a comma-separated list of OAuth response keys; the first non-blank value populates that custom field. Leave the field blank to ignore it.

### Example: Microsoft Azure AD

The Microsoft preset fills in:

```
Login Field(s): userPrincipalName
Email Field(s): mail,userPrincipalName
First Name Field(s): givenName
Last Name Field(s): sn,surname
```

## Security

- State parameter and nonce tie the answer of the provider to the login attempt
- The id_token must be signed, from the expected issuer, for this application and not expired
- PKCE in the OAuth flow, on by default
- Token, JWKS, user info and discovery URLs only over https (plain http is accepted for localhost)
- Accounts are linked to the identity at the provider, not to a login or address
- An account belongs to one provider, also when logins or addresses are the same at another one
- The client secret is not shown in the pages, nor written to the log
- Validates OAuth responses before user creation
- Generates secure random passwords for OAuth users
- Logs all authentication attempts for auditing

## Troubleshooting

### OAuth Configuration Issues
1. Verify all URLs are accessible from your Redmine server
2. Check client ID and secret are correct
3. Ensure redirect URI matches exactly
4. Review Redmine logs for detailed error messages

### User Creation Problems
1. Check that required user data (email, username) is provided by OAuth
2. Verify user doesn't already exist with conflicting data
3. Ensure Redmine has permissions to create users

### After an update from an earlier version
1. Run the plugin migrations: the settings become the first provider, and the links between accounts and identities have their own table. The app registration at the provider does not change
2. Open Administration → BlessThis SSO: it lists what is missing (an expected issuer, an https URL). SSO logins are refused until that list is empty
3. For Microsoft, check that the expected issuer contains your tenant ID and that the login field is in the user info (`userPrincipalName` with the Graph URL)
4. Earlier versions filled in `name` as the first login field. Where that list was never changed, `name` is left out now. If your logins really come from `name`, enter it as login field yourself
5. The values you saved for auto-create, PKCE and the MFA bypass stay as they are; consider turning PKCE on

### "This Redmine account is linked to another identity"
The login or address belongs to an account that another identity at the provider signs in with. If the person got a new account at the provider, use the `unlink` task from [Linked accounts](#linked-accounts).

### SSO-Only Mode Recovery
If locked out due to SSO-only mode:
1. Use the rake command: `rake redmine:bless_this_sso:disable_sso_only`
2. Or access your Redmine database and run the SQL command shown in the admin interface
3. Restart Redmine to clear cached settings

## License

This plugin is released under the MIT License.

## Contributing

1. Fork the repository
2. Create a feature branch
3. Commit your changes
4. Push to the branch
5. Create a Pull Request
