# sudo_confirm

Run 2026-12-25T15:54:40.969Z against http://127.0.0.1:3100.

| screenshot | user | URL | shows |
|---|---|---|---|
| ![](sudo_confirm-button.png) | anonymous | `/my/account` | Mail changed in My account after the sudo window has passed: the password form of core, and below it the button for who signs in at the provider |
| ![](sudo_confirm-refused-namesake.png) | anonymous | `/oauth/callback?state=1b155fd23334ed9a24d5617a9a33a9b7&code=cbf2e8a4997ceb80e227f465` | Signed in at the provider as somebody else: refused, with a button to try again |
| ![](sudo_confirm-refused-noauthtime.png) | anonymous | `/oauth/callback?state=8654e0eac32aec367233859abc610226&code=ca61cf6759bb391fd6442b6c` | The provider sends no auth_time: refused, the message says what an administrator has to add |
| ![](sudo_confirm-refused-longago.png) | anonymous | `/oauth/callback?state=3f7fe46bb3e48f959c5ec40e315e6409&code=1a7e10966b845e22c5d42777` | The sign-in at the provider is an hour old: refused |
| ![](sudo_confirm-confirmed.png) | anonymous | `/my/account` | Signed in again at the provider: the change is saved, core shows its own message in My account |
| ![](sudo_confirm-dialog.png) | anonymous | `/my/account` | An additional mail address, added in a dialog: the button is in core's dialog too |
| ![](sudo_confirm-dialog-confirmed.png) | anonymous | `/users/19/email_addresses` | After the confirmation: the page with the additional addresses, with the new one |
| ![](sudo_confirm-admin-settings.png) | anonymous | `/settings?` | An administrator opened Administration > Settings and confirmed at the provider: the page that was asked for |
| ![](sudo_confirm-not-linked.png) | reporter | `/my/account` | A user without a linked identity: core's form, no button |
