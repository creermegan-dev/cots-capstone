# Email-code password recovery

> Phase 1A local implementation: the new receipt-backed endpoint supersedes the
> direct-client protocol below. See [the integrity and rollout guide](../../docs/PASSWORD_RECOVERY_INTEGRITY.md).
> No hosted settings, secrets, functions, or migrations have been changed by this implementation.

## Legacy protocol (older APKs)

> Updated 2026-11-26: `recovery.html` is now the branded COTS Monitor template.
> See `EMAIL_TEMPLATES_SETUP.md` for all three templates and their subjects.

The app's Forgot Password flow calls Supabase `/recover`, verifies the code
with `OtpType.recovery`, and updates the password with a separate in-memory
Auth client. It never uses a privileged key, trusts a device, edits a role, or
opens the dashboard. The user signs in normally after resetting the password.

## Hosted change pending approval

In Supabase Dashboard → Authentication → Email Templates → Reset Password,
back up the existing subject and body. Change only:

- Subject: `Reset your COTS Monitor password`
- Body: the contents of `recovery.html` in this directory.

The required variable is `{{ .Token }}`. Do not change signup, Magic Link,
SMTP credentials, device trust, role slots, RLS, or database data.
The current email sender must support delivery to the user's address; this
template does not change sender restrictions or Auth rate limits.

Do not send recovery messages or change real passwords merely to test.
Mocked HTTP/widget tests cover the app flow. Actual delivery and hosted settings
must be checked separately after the template update is approved.
Keep the existing supervised owner tools as a fallback.

References:

- https://supabase.com/docs/reference/dart/auth-resetpasswordforemail
- https://supabase.com/docs/reference/dart/auth-verifyotp
- https://supabase.com/docs/guides/auth/auth-email-templates
