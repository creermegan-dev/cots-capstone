# Capstone submission preparation and controlled release plan

Stage 1 prepared 2026-12-12 for `fix/confidence-threshold-85`. This document
records preparation; no staging, commit, push, production access, secret rotation,
deployment, signing change or APK build has been executed. Broad Phases 1C/1D
remain paused. No new application feature or testing infrastructure is required.

## Current release metadata and accepted evidence

Source/About version is **1.0.5+2005**; Android version name remains **1.0.5**.
The authorized 2026-12-13 correction raises only the build code above the published
APK code 2004. The earlier 1.0.5+6 build and historical validation records remain
preserved; this correction does not certify manual device acceptance. Application
ID, signing configuration and backend functionality are unchanged.

Approved team:

| Member | Role |
| --- | --- |
| Angel Lyhksine Mayor | Project Manager |
| Meariell Deace Bantillo | System Analyst |
| Megan Creer | System Developer |

| Accepted local validation | Result |
| --- | --- |
| Migrations | All 49 applied successfully in the accepted disposable validation |
| pgTAP | 1,161 assertions across 43 files, zero failed |
| Flutter full suite | 580 passed, zero failed |
| Edge Function unit tests | 36 passed, zero failed |
| Affected entrypoint type checks | Both passed |
| Combined Phase 1A/1B native Auth | Passed: two root tests and eight Phase 1B steps |
| Native provisioning regression | All seven subtests passed |
| F1 unchanged Administrator-handler failure path | PASS after the targeted database correction |
| Analyzer | Zero errors/warnings; 29 informational notices |
| F2-F6 runtime verification | BLOCKED by local network isolation; not executed in the later attempt |
| F7 older APK | Deferred; prioritize final APK acceptance |

Historical validation is retained: the earlier clean run applied 48 migrations
and passed 1,121 assertions across 42 files, with 580 Flutter tests, 36 Edge unit
tests, both type checks, combined native Auth and zero analyzer errors/warnings
plus 29 infos. Earlier implementation-era results remain in the Phase 1A/1B
records; v1.0.3 release notes remain historical. F1 added one migration and 40
assertions. This documentation-only stage does not rerun completed suites or
certify hosted, inbox-delivery or final-device behavior.

## Focused verification and capstone scope

F1 covers the actual native server-metadata UPDATE after Auth user/profile
insertion. The restriction is established in that transaction, and the read-time
predicate fails closed for marked accounts missing genuine current completion
evidence. No historical account is automatically repaired, unlocked or deleted.

F2-F6 stopped at isolation preflight. CLI ports were published beyond loopback;
the active Public Windows Firewall profile allowed the Docker backend inbound
TCP from any remote address/port, and no applicable overriding block was found.
External-device isolation was not established. The stack is stopped and evidence
is retained. No firewall modification, Compose environment or further local
infrastructure investigation is planned. This is a local verification constraint,
not a newly demonstrated application authorization bypass. All blocked checks
remain unpassed; carry essential checks into separately approved final acceptance.

Automated reconciliation, delivery tracking/outbox, immediate signed-URL
revocation architecture, unrelated refactoring, UI redesigns and dependency
upgrades are deferred. The 29 analyzer infos do not justify scope expansion.

## Exact proposed staging allowlist

This is the **changed/new-file delta**, not the complete checkout manifest.
Already tracked platform sources, assets, models, lockfiles, tests and earlier
migrations remain part of the source package. The progression was 83, then 89,
then 92 content paths; Stage 1 adds only `.gitignore`, for **93 content paths**.
The three accepted F1 files are included. No external harness, raw evidence,
backup, machine state or private runtime material is a staging candidate.

<!-- staging-allowlist:start -->
```text
.env.example
.gitignore
README.md
docs/DEVICE_VERIFICATION.md
docs/FORCED_PASSWORD_COMPLETION_INTEGRITY.md
docs/LOCAL_VALIDATION.md
docs/PASSWORD_RECOVERY_INTEGRITY.md
docs/RELEASE_FOCUSED_VERIFICATION_PLAN.md
docs/RELEASE_PREPARATION.md
docs/SUPABASE_STEP1.md
docs/authentication_manual_acceptance.md
lib/core/secure_supabase_local_storage.dart
lib/features/admin/layout/admin_nav_entries.dart
lib/features/admin/models/admin_user_models.dart
lib/features/admin/screens/admin_activity_logs_screen.dart
lib/features/admin/screens/admin_notifications_screen.dart
lib/features/admin/screens/admin_record_details_screen.dart
lib/features/admin/screens/admin_records_submissions_screen.dart
lib/features/admin/screens/admin_settings_screen.dart
lib/features/admin/screens/admin_shell_screen.dart
lib/features/admin/screens/admin_users_screen.dart
lib/features/admin/widgets/admin_add_user_dialog.dart
lib/features/admin/widgets/admin_user_profile_modal.dart
lib/features/auth/auth_wrapper.dart
lib/features/auth/force_password_change_screen.dart
lib/features/auth/signup_screen.dart
lib/features/user/cots_map_page.dart
lib/features/user/notifications_screen.dart
lib/features/user/profile_page.dart
lib/models/account_status.dart
lib/models/activity_log.dart
lib/models/cots_detection_result.dart
lib/models/user_model.dart
lib/providers/auth_provider.dart
lib/services/activity_log_repository.dart
lib/services/admin_account_service.dart
lib/services/auth_service.dart
lib/services/capture_service.dart
lib/services/notification_repository.dart
lib/services/password_recovery_service.dart
lib/services/scan_record_service.dart
lib/services/supabase_auth_service.dart
lib/services/supabase_record_service.dart
pubspec.yaml
supabase/config.toml
supabase/functions/.env.example
supabase/functions/_shared/temporary_credentials.ts
supabase/functions/_shared/temporary_credentials_test.ts
supabase/functions/admin-create-user/auth.integration.test.ts
supabase/functions/admin-create-user/index.ts
supabase/functions/admin-create-user/issuance.test.ts
supabase/functions/admin-create-user/issuance.ts
supabase/functions/admin-create-user/provisioning_restriction.integration.test.ts
supabase/functions/password-recovery/auth.integration.test.ts
supabase/functions/password-recovery/index.ts
supabase/functions/password-recovery/recovery.html
supabase/functions/password-recovery/recovery.test.ts
supabase/functions/password-recovery/recovery.ts
supabase/functions/password-recovery/transport.test.ts
supabase/functions/password-recovery/transport.ts
supabase/migrations/20261126000100_activity_logs.sql
supabase/migrations/20261126000200_admin_created_accounts.sql
supabase/migrations/20261126000300_realtime_notifications.sql
supabase/migrations/20261126000400_admin_directory_account_details.sql
supabase/migrations/20261126000500_log_password_reset.sql
supabase/migrations/20261210000100_password_recovery_audit_integrity.sql
supabase/migrations/20261210000200_forced_password_completion_integrity.sql
supabase/migrations/20261211000100_admin_setup_marker_restriction.sql
supabase/templates/EMAIL_TEMPLATES_SETUP.md
supabase/templates/RECOVERY_SETUP.md
supabase/templates/confirmation.html
supabase/templates/magic_link.html
supabase/templates/recovery.html
supabase/tests/database/step31_activity_logs.test.sql
supabase/tests/database/step32_admin_created_accounts.test.sql
supabase/tests/database/step33_realtime_notifications.test.sql
supabase/tests/database/step34_admin_directory_details.test.sql
supabase/tests/database/step35_password_reset_log.test.sql
supabase/tests/database/step36_password_recovery_integrity.test.sql
supabase/tests/database/step37_forced_password_completion.test.sql
supabase/tests/database/step38_admin_setup_marker.test.sql
supabase/tests/database/step8_capture_notifications.test.sql
test/admin_accounts_test.dart
test/admin_activity_logs_test.dart
test/device_verification_flow_test.dart
test/expert_submission_details_test.dart
test/notifications_realtime_test.dart
test/password_recovery_service_test.dart
test/remember_me_test.dart
test/secure_supabase_local_storage_test.dart
test/signup_existing_email_test.dart
test/stage13_map_test.dart
test/supabase_auth_mapping_test.dart
```
<!-- staging-allowlist:end -->

The already existing deletion of
`docs/testing/~$TS_Monitor_Remote_Testing_Checklist.docx` is a separate review
item. It is not included in the 93-path staging command. Do not delete/untrack
anything or stage all tracked deletions without separate approval. Keep the real
checklist DOCX files. All 49 migration source files must be present through the
existing index plus this reviewed delta; deployed migrations are never edited.

## Proposed staging commands - do not execute yet

Run only after separate staging approval, from the project root. This extracts
exactly the allowlist above, preserving literal paths and avoiding blanket adds:

```powershell
$doc = Get-Content -LiteralPath docs/RELEASE_PREPARATION.md -Raw
$match = [regex]::Match($doc, '(?s)<!-- staging-allowlist:start -->\s*```text\r?\n(.*?)\r?\n```')
if (-not $match.Success) { throw 'Staging allowlist not found' }
$paths = @($match.Groups[1].Value -split '\r?\n' | Where-Object { $_ })
if ($paths.Count -ne 93) { throw 'Expected exactly 93 reviewed paths' }
git --literal-pathspecs add --dry-run -- $paths
# Execute the next line only after reviewing the dry-run and receiving approval.
git --literal-pathspecs add -- $paths
git diff --cached --name-status
git diff --cached --check
```

Review the staged diff privately and confirm it equals the approved list before
any later commit/push. No staging command above was run during preparation. Do
not use `git add .`, `git add -A`, forced adds, cleanup or blanket untracking.

## Ignore rules applied; existing tracked files preserved

Stage 1 adds focused rules in [the root .gitignore](../.gitignore) for local
inspection directories, editor settings, backup variants, generated checklist
QA outputs, test output, known private signing/runtime JSON filenames and DB dump
formats. Existing secret-env, key/keystore, linked-metadata, log and build-output
rules remain. Reviewed `.env.example` files remain available.

Ignore rules do not remove already tracked content or history. The tracked debug
keystore, skill copies and checklist QA/lock material remain untouched; separate
approval is required for any index cleanup. The debug identity is publicly known,
not a private production key. No source asset, backup, evidence or map dataset was
deleted. Unselected helper scripts and map drafts remain outside this delta.

Never commit real env/secrets, private signing keys, database dumps, sessions,
user passwords/codes/tokens, raw diagnostic output, exposed disposable signing
material, backup manifests containing sensitive data, or APK/AAB build artifacts.
Use only sanitized summaries for submission. The previously proposed portable
validation runner/adapter is deferred, not a required new capstone deliverable.

## Controlled release plan - every action requires separate approval

1. **Finalize GitHub source.** Review the documentation/93-path delta and signing
   decision; obtain staging/commit/push approval, commit the reviewed state on
   `fix/confidence-threshold-85`, and push the approved branch. Record the
   frozen revision. No commit, tag or remote operation is performed by Stage 1.
2. **Verify the actual Supabase target.** With production-read approval, verify
   project identity, applied migration history and Auth version/native audit
   behavior. The accepted local native version is Auth v2.197.0/PostgreSQL 15.19;
   that does not assert the live version. Check required MFA/reauthentication,
   device-trust, gateway and email settings without logging secrets.
3. **Preserve restorable release backups.** Securely retain database schema/data
   including profiles, Auth-relevant state, roles/policies, issuance/witness/audit
   history and storage metadata; preserve function bundles/static assets, email
   templates, configuration and existing APK/signing identity. Verify the supported
   Auth/Storage recovery procedure; a DB dump alone is not a backup of object
   bytes or all hosted settings. Keep secrets privately, outside Git/evidence.
4. **Rotate the exposed Brevo API credential.** During the approved release
   window, pause affected provisioning/recovery mail flows, create the replacement
   with required transactional permissions, revoke the exposed credential and
   update server-only `BREVO_API_KEY` for both `admin-create-user` and
   `password-recovery`. Never restore the compromised key on rollback or
   put a value in a command transcript. Verify the sender. Brevo SMTP keys are
   separate from API keys: confirm which credential Auth SMTP uses; rotate an
   affected SMTP key only with approval. No rotation or provider access occurred
   here. See [API keys](https://help.brevo.com/hc/en-us/articles/209467485-Create-and-manage-your-API-keys)
   and [SMTP keys](https://help.brevo.com/hc/en-us/articles/7959631848850-Create-and-manage-your-SMTP-keys).
5. **Deploy only confirmed pending backend changes.** Quiesce old create/resend/
   recovery workers before transition. If target history confirms they are pending,
   apply these NEW migrations in order:
   - `20261210000100_password_recovery_audit_integrity.sql` (Phase 1A)
   - `20261210000200_forced_password_completion_integrity.sql` (Phase 1B)
   - `20261211000100_admin_setup_marker_restriction.sql` (F1)
   Never replay all 49 blindly or edit deployed migrations. Historical records say
   the November 26 migrations were already deployed; verify that before acting.
   Deploy only the compatible `password-recovery` and `admin-create-user`
   changes and required static recovery HTML/configuration. Preserve other functions.
   Verify gateway behavior and native witness permissions; do not disable checks
   to hide a deployment error. Keep old incompatible workers quiescent.
6. **Confirm APK signing/install compatibility.** The current Android release
   uses the tracked debug keystore. Decide the capstone signing approach explicitly;
   do not silently replace it. Compare the final certificate, package identity
   and version with the installed build. A different signer needs a separately
   approved fresh install; protect unsynchronised submissions before uninstalling
   or clearing data. Dedicated production signing is not automatically required
   by this capstone scope. Preserve the existing signing key and application ID.
7. **Build the final APK from the frozen approved revision.** Supply public client
   configuration for the intended compatible backend only; keep server secrets
   out of Dart defines. Source is 1.0.5+2005 after the approved build-code correction;
   visible Android version name remains 1.0.5.
   Record actual version, build mode, supported devices/ABIs, signing fingerprint,
   file size and SHA-256 checksum after the approved build. Publish the APK as a
   release asset, never as a Git-tracked build output.
8. **Perform actual Android acceptance for every role.** Use designated synthetic
   Diver, Expert and Administrator accounts. Cover the checklist below and existing
   detection/map/submission/review/report workflows. Preserve observed results and
   actual screenshots; no existing automated result is a manual pass.
9. **Confirm actual emails.** With explicit send/test approval, verify registration,
   device verification, temporary-password and recovery emails using dedicated
   addresses. Check branding, correct/wrong/expired/reused codes, password update
   and subsequent login. Record arrival/submission outcomes without credentials.
   Issuance audit wording is not delivery evidence; even provider acceptance is
   not inbox confirmation. Delivery tracking infrastructure remains deferred.
10. **Close essential blocked authorization checks safely.** On a separately
    approved acceptance target, verify partial/pending denial, safe interrupted
    provisioning, protected Storage/new URL denial, recipient/role isolation and
    basic mail-failure handling. Use ordinary app/API roles and test-owned data;
    no direct production fixture mutations, audit deletion or policy/grant changes.
    Prior URL expiry and identifier-only DELETE behavior are platform limitations
    to document separately. Do not claim a blocked hard-DELETE diagnostic passed
    or force production deletes merely to generate an event. Confirmed mandatory
    defects require the smallest separately approved correction.
11. **Demonstrate notifications and logs, then finish submission.** Show immediate
    role-relevant notifications/counts, read/unread changes, protected audit search/
    filtering and relevant activity-to-notification links. Produce the User Manual
    PDF, feature evidence and all-role video; verify the landing page's actual final
    APK download and private evaluator access, then complete the approved LMS
    package. Do not invent hosted links or mark pending deliverables complete.

Required server variables (placeholder values only):

```text
SUPABASE_URL=<platform-injected-target-url>
SUPABASE_ANON_KEY=<platform-injected-public-key>
SUPABASE_SERVICE_ROLE_KEY=<platform-injected-server-only-key>
PASSWORD_RECOVERY_SECRET=<dedicated-base64url-32-random-bytes>
BREVO_API_KEY=<replacement-server-only-transactional-key>
BREVO_SENDER_EMAIL=<verified-sender-address>
TEMPORARY_PASSWORD_HOURS=<approved-1-to-168-hours-default-72>
```

Keep the existing recovery secret stable unless separately authorized to rotate
it; changing it affects outstanding proofs. Optional branding variables remain
`BREVO_SENDER_NAME`, `COTS_LOGO_URL` and `COTS_APP_URL`. Use server-only
[Supabase secrets](https://supabase.com/docs/guides/functions/secrets), never app
configuration or published evidence.

## Final APK acceptance checklist - all pending

These boxes are intentionally unchecked. Record device/build, role, observed
outcome and real evidence only when each authorized check is executed.

- [ ] Verify APK version 1.0.5+2005, certificate,
      checksum, installation/update behavior and preservation of offline data.
- [ ] Diver, Expert and Administrator can sign in through their appropriate routes;
      unauthorized roles cannot open protected functionality or Administrator logs.
- [ ] Registration requires email verification; valid code succeeds, and wrong,
      expired and already-used codes/links fail safely.
- [ ] Administrator creation generates a temporary password and an actual branded
      email arrives at the approved test inbox.
- [ ] First login requires replacement; protected screens/data stay restricted
      until genuine server-confirmed completion. Interrupted completion/restart
      can finish without requesting an invalidated temporary password.
- [ ] Interrupted creation remains restricted; approved manual handling is safe
      and does not clear flags, fabricate evidence or rewrite audit history.
- [ ] Forgot/reset password sends the actual branded recovery email; completed
      change supports login, expiry/replay is rejected, and audit records are genuine.
- [ ] Real-time notifications arrive without manual refresh and the count updates.
- [ ] Mark read/unread, mark all read and clear/dismiss update the list and count.
- [ ] Role/recipient relevance is correct across all three roles; restricted users
      receive no protected notification contents.
- [ ] Test-owned protected Storage access and unauthorized new signed URLs are
      denied for restricted accounts; authorized controls succeed.
- [ ] Basic mail-submission failure is reported without unlocking accounts or
      claiming inbox delivery; existing registered-account Resend is demonstrated.
- [ ] Administrator logs show relevant activity; search, role/module/status/date
      filtering and details work, and unauthorized viewing/edit/deletion is denied.
- [ ] Relevant audit/workflow activities produce the appropriate notifications.
- [ ] Existing COTS capture/removal, detection/location, offline synchronisation,
      Expert review, map and report flows operate on the final device/build.
- [ ] Final manual PDF, feature evidence and all-role video match the accepted APK;
      landing download, evaluator instructions/accounts and LMS artifacts work.

F7 older-APK testing is deferred where safe targeting is unavailable; it does
not replace final APK acceptance. New protocol-2 clients can fail closed against
older backends; old APKs retain retry/recovery-audit limitations. Coordinate the
compatible backend/client before reopening pending-account workflows.

## Rollback and preservation boundaries

Pause affected flows and retain restrictions, receipts, witnesses, confirmed
operations, the existing recovery audit outbox and append-only audit history.
Prefer a separately approved
forward repair migration. Never restore a vulnerable logger/hash-based completion,
clear uncertain fences, delete historical accounts or restore the exposed Brevo
credential. Client/function rollback needs a compatible secure backend; it cannot
undo a committed native password update. Keep all existing backups and evidence.

Preserve RECOVERY_SETUP.md's historical provenance exception: matching current
hashes cannot certify reconstructed original byte-level line endings. Private raw
archives may contain exposed disposable material and must not be published.
