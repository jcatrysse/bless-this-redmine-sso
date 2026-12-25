# sudo_confirm

Run 2026-12-25T15:39:58.118Z against http://127.0.0.1:3100.

| screenshot | user | URL | shows |
|---|---|---|---|
| ![](sudo_confirm-button.png) | anonymous | `/my/account` | Mail changed in My account after the sudo window has passed: the password form of core, and below it the button for who signs in at the provider |
| ![](sudo_confirm-refused-namesake.png) | anonymous | `/oauth/callback?state=f44d251d51afef03c693796fcc6bba20&code=a307feb1fd99576deb919b1b` | Signed in at the provider as somebody else: refused, with a button to try again |
| ![](sudo_confirm-refused-noauthtime.png) | anonymous | `/oauth/callback?state=724e059f1fc3da980ef748ff7fd7734a&code=3777e22f5e7170b77def37af` | The provider sends no auth_time: refused, the message says what an administrator has to add |
| ![](sudo_confirm-refused-longago.png) | anonymous | `/oauth/callback?state=b1b3fb43fa629688843676f6a0814eac&code=9d8c847c11a8482079ff4af5` | The sign-in at the provider is an hour old: refused |
| ![](sudo_confirm-confirmed.png) | anonymous | `/my/account` | Signed in again at the provider: the change is saved, core shows its own message in My account |
| ![](sudo_confirm-dialog.png) | anonymous | `/my/account` | An additional mail address, added in a dialog: the button is in core's dialog too |
| ![](sudo_confirm-dialog-confirmed.png) | anonymous | `/users/17/email_addresses` | After the confirmation: the page with the additional addresses, with the new one |
| ![](sudo_confirm-admin-settings.png) | anonymous | `/settings` | An administrator opened Administration > Settings > Display and confirmed at the provider: the page that was asked for |
| ![](sudo_confirm-not-linked.png) | reporter | `/my/account` | A user without a linked identity: core's form, no button |
