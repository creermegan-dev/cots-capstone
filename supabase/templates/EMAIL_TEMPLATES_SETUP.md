# COTS Monitor branded email templates

Capstone checklist I.2 / I.3: every account email uses the COTS Monitor logo,
name, teal colour scheme, clear instructions, and a responsive layout.

| Email | Sent when | Template file | Supabase Dashboard template |
| --- | --- | --- | --- |
| Verification code | A Diver registers (and on first sign-in if not yet confirmed) | `confirmation.html` | **Confirm signup** |
| Sign-in code | Signing in on a new device | `magic_link.html` | **Magic Link** |
| Recovery code | Forgot Password | `recovery.html` | **Reset Password** |
| Temporary credentials | The Administrator adds a user | built by `supabase/functions/_shared/temporary_credentials.ts`, sent through Brevo | (not a Supabase template) |

All three Supabase templates show the one-time code (`{{ .Token }}`), which
the app asks for. They contain no links that sign anyone in.

## Local development

`supabase/config.toml` points the local stack at these files
(`[auth.email.template.*]`), so local emails (Mailpit) use them automatically.

## Hosted project (do once, then after any template change)

1. Supabase Dashboard -> **Authentication -> Emails** (Email Templates).
2. For each row in the table above, open the matching template, set the subject
   below, and replace the body with the full contents of the file.
   - Confirm signup: `Confirm your COTS Monitor account`
   - Magic Link: `Your COTS Monitor sign-in code`
   - Reset Password: `Reset your COTS Monitor password`
3. Save each template, then send yourself one of each (register a test
   account, sign in on a second device, use Forgot Password) and check the
   logo, colours, and code on a phone and on a computer. Check the Spam folder
   too.

The logo loads from
`https://raw.githubusercontent.com/creermegan-dev/cots-capstone/main/assets/images/cots_logo.png`.
It only displays while the repository is public and the file exists on
`main`. If the repository is private, upload `assets/images/cots_logo.png` to a
public Supabase Storage bucket and replace that URL in the three files (and
set `COTS_LOGO_URL` for the admin-create-user function).

Use a custom SMTP sender (Brevo SMTP or a Gmail app password, see
`docs/DEVICE_VERIFICATION.md`): Supabase's built-in sender is heavily rate
limited and may not deliver to every address.
