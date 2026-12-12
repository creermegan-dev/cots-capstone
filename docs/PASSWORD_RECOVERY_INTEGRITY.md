# Phase 1A: password recovery audit integrity

## Submission preparation addendum - 2026-12-12

Accepted post-F1 LOCAL results: **49 migrations; 1,161 pgTAP assertions across
43 files; 580 Flutter tests; 36 Edge unit tests; both entrypoint type checks;
combined Phase 1A/1B native Auth; all seven provisioning regression subtests; F1
through the unchanged Administrator handler PASS**. Analysis: **0 errors,
0 warnings, 29 informational notices**. These suites were not rerun for Stage 1.

F1 adds `20261211000100_admin_setup_marker_restriction.sql` after the two Phase
1A/1B migrations. The native metadata-update guard and read-time fail-closed
predicate preserve recovery and witness/audit protections. No deployed migration
was edited. Missing historical issuance/evidence still requires authorized review;
there is no automatic repair or unlock.

F2-F6 runtime verification remains BLOCKED by local network isolation, not a new
demonstrated application defect. The attempted stack is stopped and no further
local infrastructure work is planned. F7 is deferred to final APK acceptance.
Live delivery, hosted rollout and final-device results remain unverified here.

Use [the controlled release plan](RELEASE_PREPARATION.md) for current sequencing,
including separately approved replacement/revocation of the exposed Brevo API
credential before email acceptance. No live secret was rotated. Publish only
sanitized evidence; never raw disposable signing material. Earlier validation,
commands and backup-provenance notes below are historical and remain intact.

## Historical local validation addendum - 2026-12-11 (48-migration run)

This addendum supersedes earlier unavailable-tooling/unexecuted-test statements
for LOCAL validation only. Historical results and backup-provenance notes below
are preserved verbatim.

| Accepted validation | Result |
| --- | --- |
| Flutter full suite | 580 passed, 0 failed |
| pgTAP | 1,121 assertions across all 42 files passed, 0 failed |
| Migration replay | All 48 migrations applied to the disposable local database |
| Edge Function unit tests | 36 passed, 0 failed |
| Affected Edge entrypoint type checks | Both passed |
| Combined Phase 1A/1B native Auth integration | 2 root tests and all 8 Phase 1B steps passed; 0 failed/skipped |
| Flutter analyzer | 0 errors, 0 warnings, 29 informational notices |

Pinned tools: Supabase CLI 3.0.0 and Deno 2.9.9. Native local stack:
PostgreSQL 15.19 and Auth v2.197.0. The pre-existing LOCAL supabase_admin login
ran the pgTAP harness; assertions retained their intended restricted roles.
No extra grants or Auth configuration changes were made to run tests. The
validated step37 fixture and HTTP 204 parser corrections are now in this repo.

Machine-local evidence is retained outside Git at
C:\dev\COTS-Final-Validation-20261211-a71e4c\evidence. This is a provenance
reference, not a public link or portable checkout dependency. See
[local validation](LOCAL_VALIDATION.md), [focused verification](RELEASE_FOCUSED_VERIFICATION_PLAN.md)
and [release preparation](RELEASE_PREPARATION.md).

The Auth suites used a local handler/test harness and native APIs, not a deployed
Edge gateway or live Brevo delivery. Pending-account Storage/Realtime transports
and the complete partial-provisioning endpoint path need the focused checks.
General RLS assertions do not establish every transport behavior. No hosted,
existing-APK or manual-device acceptance is implied. Phases 1C/1D remain paused.


Status: LOCAL IMPLEMENTATION ONLY. No function deployment, migration push,
production query, live secret change, commit, push, or APK build is authorized.

## Why a receipt is required

The cached project Auth version is v2.197.0 (not a live version assertion).
Its POST /verify path issues OTP sessions for recovery and magic-link verification.
Both flows share recovery-token storage and the user_recovery_requested Auth audit
action. The Dart SDK's PASSWORD_RECOVERY event follows the verification type
passed by the client. None of these signals independently proves recovery intent.

Sources inspected:
- https://github.com/supabase/auth/blob/v2.197.0/internal/api/verify.go
- https://github.com/supabase/auth/blob/v2.197.0/internal/api/mail.go
- https://github.com/supabase/auth/blob/v2.197.0/internal/api/magic_link.go
- https://supabase.com/docs/reference/javascript/auth-admin-generatelink

## Protocol and trust boundary

1. `request`: reserve a cryptographically random 256-bit receipt. The database
   applies durable limits: one send per normalized address per 60 seconds,
   five per rolling one-hour bucket per address, 30 per IP-hint bucket, and 100
   globally. These are hard server limits, not UI limits. The global and address
   limits apply even if an infrastructure layer does not sanitize the IP hint.
   The windows restart after one hour from their first request, not on wall-clock
   hour boundaries. Address/IP bucket identifiers are domain-separated HMACs.
2. Background work checks an existing active, non-banned account, calls native
   `admin.generateLink(type: recovery)` (never signup), stores a keyed code
   fingerprint, and sends the branded recovery HTML via Brevo. Unknown, disabled,
   delivery-failed and limited addresses receive the same foreground response.
   Account lookup and email delivery latency are outside that response path.
3. `verify`: at most five attempts within ten minutes. A matching receipt/code is
   claimed once, verified by native Auth, then bound to the actual subject and
   existing session. Resend invalidates previous uncompleted receipts.
4. The client receives an AES-GCM sealed proof, not an access/refresh token. HKDF
   derives separate encryption and HMAC keys from the dedicated 32-byte secret.
   The native access token is encrypted inside the proof, held only in memory;
   refresh tokens are discarded. Do not log or persist proofs or receipt values.
5. `complete`: atomically claim one operation. Use its native user session for
   PUT /auth/v1/user, never an admin password update. Native password strength,
   same-password, MFA, reauthentication and session requirements remain intact.
6. Only an observed native success permits backend confirmation. The database
   additionally checks that the stored credential changed from its private
   baseline. A changed hash alone NEVER confirms a timed-out operation.
7. Confirmation is a durable outbox entry. Audit insertion and completion are
   atomic, row-locked and uniquely keyed by a non-secret operation ID. Retries
   return completion without repeating the Auth PUT. The cron outbox drains only
   confirmed operations; it never promotes updating/uncertain work.

The database trusts the service-only attestation from the reviewed Edge worker,
not an arbitrary client assertion. A compromised service-role key remains outside
this protocol's protection; it already has backend administration powers.

The new BEFORE INSERT audit guard rejects password_reset entries without a
matching confirmed operation, including attempted inserts from other routines.
The generic log_activity allowlist excludes password_reset. The legacy reset
logger always refuses to write. No historical audit rows are rewritten, removed,
backfilled, or reclassified. The provenance column is nullable for old events.

## Failure handling and unavoidable limitations

- Definitive native rejections can retry within the receipt lifetime.
- Network/5xx/unknown update outcomes remain uncertain. Retrying in Flutter asks
  for status; it never blindly submits another password update.
- After observed Auth success, an audit delivery problem returns confirmed
  password success with audit_pending. Durable confirmed rows can be drained
  safely even after expiration, independently of the original session.
- A process death or lost database acknowledgment between native Auth success
  and durable confirmation can leave a missing audit entry. There is no atomic
  transaction spanning Auth HTTP and application PostgreSQL. Such work is not
  reconstructed from a hash difference because another session may have changed
  it. New receipt issuance is blocked until the old in-flight receipt expires.
- Interrupted verification cannot reuse a consumed native code; request a new
  code. Cancel is best effort; server expiration is authoritative.
- Backend cold starts/global limits and asynchronous mail delivery can delay
  recovery. They must be load-tested for the expected evaluator population.
- Native limits/CAPTCHA attached to the public /recover endpoint do not wrap
  admin generation. The explicit receipt, global and address limits compensate
  for throttling, but a deployment with mandatory CAPTCHA needs an independently
  approved server-verified CAPTCHA integration before rollout. Do not disable an
  existing CAPTCHA setting to accommodate this implementation.
- No Auth user-table trigger or direct password-hash write is introduced.
- pg_cron must exist for automatic outbox retries. Without it, use a separately
  authorized owner call to `cots_private.drain_recovery_audit_outbox()`.

## Other audit entry points reviewed

The migration sources were searched for every audit_events insert. Registration,
email confirmation, device trust, personnel verification, capture/media workflows,
Expert decisions, assessments, site coverage, temporary credentials and supervised
recovery use fixed action names. Their existing grants and authorization checks
remain unchanged. Supervised/independent recovery events describe approval or
consumption, not verified native password updates. Generic login/logout and
password_changed entries remain client-reported activities; Phase 1A does not
upgrade their evidentiary meaning. The general RPC now accepts only an empty
details object or the existing client's fixed platform enum; arbitrary nested
descriptions or credential fields are rejected. Older clients in this repository
already send that supported shape.

## Environment (placeholders only)

Supabase supplies SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY to the
Edge runtime. Never put server keys in Flutter dart-defines or source control.

```dotenv
SUPABASE_URL=https://YOUR_PROJECT.supabase.co
SUPABASE_ANON_KEY=YOUR_PUBLIC_CLIENT_KEY
SUPABASE_SERVICE_ROLE_KEY=YOUR_SERVER_ONLY_SERVICE_KEY
BREVO_API_KEY=YOUR_SERVER_ONLY_BREVO_KEY
BREVO_SENDER_EMAIL=verified-sender@example.invalid
PASSWORD_RECOVERY_SECRET=BASE64URL_OF_32_CRYPTOGRAPHICALLY_RANDOM_BYTES
```

This secret is dedicated to recovery, not an existing JWT/signing key. Rotation
invalidates outstanding encrypted proofs. No live secret was generated or set.
The endpoint uses the existing branded recovery template copied as a static
function asset. Changes to branding should be reviewed in both copies later.

## Local validation

Implementation validation on 2026-12-10:
- Affected Flutter service/screen tests: 20 passed, zero failed.
- Full Flutter suite: 561 passed, zero failed (previous baseline 557).
- Flutter analysis: the same 29 pre-existing informational findings, no new ones.
  Default analysis exits nonzero for infos; this is not a zero-finding result.
- Deno type checking passed. Edge tests: 22 passed, zero failed; the real Auth
  integration was explicitly skipped. The same 22 unit/transport cases also pass
  under Node 24. These are not 44 distinct tests.
- Docker, PostgreSQL tools and a local Auth stack are unavailable in this shell.
  Neither the new migration nor pgTAP nor real Auth integration was executed.
  The previous 1,038-check/40-file database result does not validate this change.
- All 46 pre-existing migration files match their pre-implementation SHA-256
  digests. The new timestamp was unused. No production operation was performed.

Backups: `.backup_before_phase1a_20261210_142459/manifest.json` lists existing
files and original migration digests. Five existing files were copied before
editing. The RECOVERY_SETUP.md copy initially failed because its destination
directory was missing; its pre-edit text was reconstructed by removing the exact
added header, and both that reconstruction and the edited header version were
preserved. Its original byte-level line endings cannot be certified. This is an
explicit exception to the requested before-edit backup procedure.

Flutter:
```powershell
flutter test --no-pub --dart-define=USE_FIREBASE=true --reporter expanded test/password_recovery_service_test.dart test/password_recovery_screen_test.dart
flutter test --no-pub --dart-define=USE_FIREBASE=true --reporter expanded
flutter analyze --no-pub
```

Edge (temporary npx runner adds no repository dependencies):
```powershell
npx --yes deno check supabase/functions/password-recovery/index.ts
npx --yes deno test --allow-env=COTS_LOCAL_AUTH_INTEGRATION,COTS_LOCAL_SUPABASE_URL,COTS_LOCAL_ANON_KEY,COTS_LOCAL_SERVICE_ROLE_KEY supabase/functions/password-recovery/recovery.test.ts supabase/functions/password-recovery/transport.test.ts supabase/functions/password-recovery/auth.integration.test.ts
```

The integration is skipped unless explicitly enabled. For a DISPOSABLE LOCAL
stack with ALL migrations, Auth and PostgREST running, set local-only values:
```dotenv
COTS_LOCAL_AUTH_INTEGRATION=1
COTS_LOCAL_SUPABASE_URL=http://127.0.0.1:54321
COTS_LOCAL_ANON_KEY=LOCAL_ONLY_PUBLIC_KEY
COTS_LOCAL_SERVICE_ROLE_KEY=LOCAL_ONLY_SERVICE_KEY
```
Run that integration with Node 24's built-in TypeScript runner:
`node --test supabase/functions/password-recovery/auth.integration.test.ts`.
It refuses non-loopback URLs and ports other than 54321/44321, rejects redirects,
captures email in memory, makes no Brevo calls, and leaves synthetic fixtures in
the disposable database because audit history is append-only. It validates real
native AMR, a real credential change, old-password rejection, generic OTP refusal,
the legacy logger and exactly one audit event. Do not print local keys or tokens.

For pgTAP, run the existing LOCAL pinned reset/test runner only after Docker is
available. Inspect each exit marker and Result: PASS; that runner's DONE marker
alone is insufficient. Its reduced-services mode does NOT provide Auth integration
coverage. Never use --linked, a hosted connection string, or a production reset.

## Proposed deployment sequence — requires separate approval

1. Restore local Docker prerequisites. Run all database tests and the real local
   Auth integration. Review actual deployed Auth behavior in an approved staging
   environment; cached versions and fabricated JWT tests do not establish it.
2. Prepare the dedicated secret, verified sender, configured abuse controls and
   private rollback material. Do not send real user codes merely to test.
3. Apply only the NEW `20261210000100_password_recovery_audit_integrity.sql`.
   Verify the outbox job and service-only grants. Do not edit deployed migrations.
4. Deploy the new function plus its static HTML and supply its server secrets.
5. Release the adapted app only after approved end-to-end acceptance checks.
   Recovery still ends at the sign-in screen; it grants no device or role access.

Older APKs keep their native password recovery, but their best-effort legacy audit
call is rejected and cannot generate a new success entry. This is intentional;
there is no safe retroactive certification of those requests. Communicate the
required app upgrade if complete audit coverage is an evaluation requirement.

## Rollback — requires separate approval

Stop issuing new receipts/disable the new endpoint and return to a compatible app
version if necessary. Leave the audit guard, hardened log_activity, historical
events, receipt completion records and outbox intact. Do not restore the vulnerable
logger or delete/reset the database. Let confirmed work drain; investigate unknown
outcomes without promoting them to success. Any database correction must be a new
forward migration. Rotating the recovery secret can revoke outstanding proofs but
must be separately authorized and coordinated with in-flight operations.
