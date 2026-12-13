# COTS Monitor

COTS Monitor is a Flutter capstone mobile application for monitoring crown-of-thorns
starfish (COTS) at dive sites in Samal, Davao Gulf, Philippines. Divers submit
geolocated photos, an on-device detector identifies COTS, Experts review detections
and verify field personnel, and the Administrator oversees sites, records, reports,
user accounts, and the audit trail.

## Release and submission status

Current source and About version: **1.0.5+2005** (Android version name **1.0.5**).
The build code was raised from 6 to 2005 to support updates over the published
code-2004 APK while preserving the application ID and signing configuration.
Final device acceptance and APK publication remain separate release steps.

Submission preparation, 2026-12-12: the accepted local baseline is **49 migrations,
1,161 pgTAP assertions across 43 files, 580 Flutter tests and 36 Edge unit tests**,
with **0 analyzer errors/warnings and 29 informational notices**. F1 is corrected
and locally validated. F2-F6 runtime verification is **BLOCKED** by local network
isolation; F7 is deferred to final APK acceptance. No new device, hosted or email
delivery result is claimed. Broad Phases 1C/1D remain paused.

- **Source:** [COTS Monitor repository](https://github.com/creermegan-dev/cots-capstone).
- **APK listing:** [existing release page](https://github.com/creermegan-dev/cots-capstone/releases).
  Current artifact availability, version and compatibility were not verified.
- **Browser demo:** [previously recorded Appetize link](https://appetize.io/app/b_i3fjcp3fuphgq3yupuzinpqaq4).
  Its availability and installed build were not verified for this release.
- **Landing page, demo video and user manual:** final verified delivery links
  remain submission tasks; no new hosted link or completed deliverable is claimed.

## Development team

| Member | Role |
| --- | --- |
| Angel Lyhksine Mayor | Project Manager |
| Meariell Deace Bantillo | System Analyst |
| Megan Creer | System Developer |

## Features and modules

### Accounts and security (all roles)
- **Registration with email verification:** new Divers confirm their email with a
  one-time code before full access; codes expire and can be resent.
- **Administrator-created accounts:** the Administrator adds a user; the server
  generates a secure temporary password and submits a branded email via Brevo.
  Actual inbox delivery still requires final acceptance testing.
  The user must set their own password on first sign-in, the app stays locked
  until they do, and unused temporary passwords expire after 72 hours.
- **Forgot / reset password:** a single-use, expiring recovery code is emailed;
  the user sets a new password without Administrator help.
- **New-device verification:** signing in on an unknown device requires an
  emailed code; only verified devices can read or change data.
- **Branded emails:** verification, sign-in, recovery, and temporary-credential
  emails use the COTS Monitor logo, name, and colours (`supabase/templates/`).
- **Role-based access** for Diver, Expert, and Administrator, enforced in the
  database (row-level security and a request gate), not only in the app.

### Real-time notifications (all roles)
- The app subscribes to Supabase Realtime to reload notifications and the unread
  badge without manual refreshing; actual final-device behavior remains to be
  demonstrated. Scheduled (pg_cron) checks create time-based
  notices such as High site levels and expiring temporary passwords.
- Notifications can be marked read or unread, marked all read, or cleared.
- Notices are role-specific: submission and review results for Divers, review
  queues and new-Diver registrations for Experts, site alerts and account
  activations for the Administrator.

### Activity logs and audit trail (Administrator)
- Sign-in, sign-out, registration, email verification, device verification,
  password changes, account creation, submissions, evidence checks, Expert
  decisions, site levels, and site coverage changes are recorded automatically.
- Each entry stores the user, role, action, module, description, date and time,
  and status. Entries cannot be edited or deleted, even by the Administrator.
- Search plus filters by role, module, status, and date range; details view.
- Relevant activities also send notifications (for example, new registrations
  and verification results).

### Diver
- Dashboard with today's activity, monthly site levels, and pending uploads.
- **COTS detection:** capture or pick a photo; an on-device YOLO model detects
  each COTS, shows labelled boxes, and estimates size; detections are sorted by
  confidence for automatic acceptance or Expert review.
- Photo location checks (EXIF GPS with phone-location fallback) and automatic
  monitoring-site assignment.
- Capture and removal (elimination) records, grouped submissions, and
  "no COTS found" surveys.
- Monthly visits / follow-up monitoring for assigned sites.
- Map of monitoring sites and submitted records.
- Offline pending submissions that synchronise when connectivity returns.
- Notifications and profile (photo, details, password change).

### Expert
- Dashboard of work needing attention.
- **Verification:** review each detected COTS, approve, correct counts, or reject.
- **Personnel verification:** verify or revoke field Divers.
- **Site coverage:** site handovers, site partners, and reassignment requests.
- Map monitoring, notifications, and monthly PDF reports.

### Administrator
- Dashboard, map monitoring, and site directory with site details.
- Records / submissions with record details and review status.
- Analytics, including detection-model comparison.
- Reports: monthly PDF report and record exports.
- **Users:** account directory, verification status, **Add user**, and resend
  temporary credentials for accounts pending setup.
- **Activity Logs** (audit trail) and notifications.
- Settings and preferences.

## Technologies

| Area | Technology |
| --- | --- |
| Mobile app | Flutter 3.44, Dart 3.12, Material 3, Provider |
| Backend | Supabase: PostgreSQL 15, Auth, Storage, Realtime, Edge Functions (Deno/TypeScript), pg_cron |
| Detection | YOLO11s ONNX model on device (`flutter_onnxruntime`) |
| Maps and location | flutter_map, latlong2, geolocator, EXIF GPS |
| Email | Supabase Auth email templates; Brevo transactional API for temporary credentials |
| Reports | `pdf` package for monthly PDF reports |
| Testing | flutter_test (widget/unit), pgTAP database tests, Deno tests |
| Legacy (rollback only) | Firebase Auth / Firestore / Storage |

The default detector is a YOLO11s ONNX export stored under the historical filename
`assets/models/yolov8_best.onnx`; see [model documentation](assets/models/README.md).

## System requirements

**To use the app**
- Android **7.0 (API 24)** or later; ARM64, ARMv7, or x86-64.
- About 1 GB free storage: historical APKs were roughly 190-275 MB (several
  on-device detection models are bundled), plus space for photos and offline
  submissions. The final artifact's size and device compatibility are unverified.
- Internet connection for sign-in, verification codes, synchronisation, and
  notifications (submissions can be queued offline).
- Camera, photo, and location permissions for detection and photo-location checks.

**To build and run from source**
- Flutter **3.44.0** / Dart **3.12.0** with Android SDK tooling.
- Windows, macOS, or Linux; 8 GB RAM recommended.
- Local validation: existing Docker Desktop/Linux Engine, Node.js, pinned
  Supabase CLI **3.0.0** and Deno **2.9.9**, plus cached dependencies. Follow
  the isolated runbook; do not install or upgrade tools implicitly.

## Install the Android app

Install only a separately approved release artifact after verifying version,
checksum and signing identity. Stage 1 preparation did not build or publish an APK;
the existing release page is not certification of the final submission artifact.

1. Once the final release is approved, use its verified landing-page/download
   link or [Releases](https://github.com/creermegan-dev/cots-capstone/releases).
   Download the specific approved APK and compare its published version/checksum.
2. Open the APK and allow installation from your browser or file manager if
   Android asks. Install only the APK published by this project.
3. Open **COTS Monitor**, then **Sign up** (Divers) or sign in with credentials
   from the Administrator. Enter the emailed code to verify your email/device.

Arrange authorized Diver, Expert and Administrator evaluator accounts privately.
Account delivery remains a submission task, not an automated-test result. Never
publish passwords or verification codes in this repository.

Android release configuration uses the tracked debug keystore. Treat that
identity as publicly known, not a private production key. Capstone distribution
needs an explicit documented signing decision; public production distribution
needs a separately approved signing plan. Do not silently change keys: updates
need signing compatibility, and uninstalling/clearing app data removes
unsynchronised submissions. No signing changes were made here.

## Run from source

```powershell
Copy-Item .env.example .env
flutter pub get
flutter devices
# Set only the authorized target URL and PUBLIC client key in .env first.
flutter run -d DEVICE_ID --dart-define-from-file=.env
```

Without explicit build-time configuration the app uses the built-in capstone
Supabase target. Do not launch it against that target for testing without approval.
An installed APK cannot be assumed safely retargetable by editing this checkout.

### Environment configuration

Use an authorized, compatible Supabase backend. Copy `.env.example` to `.env`,
fill in PUBLIC client values only, and pass it explicitly to Flutter:

```powershell
Copy-Item .env.example .env
flutter run -d DEVICE_ID --dart-define-from-file=.env
```

| Variable | Where it is used | Description |
| --- | --- | --- |
| `SUPABASE_URL` | App | Supabase project URL |
| `SUPABASE_PUBLISHABLE_KEY` | App | Public (anon/publishable) client key |
| `USE_FIREBASE` | App / tests | `true` only for the legacy Firebase rollback path |
| `BREVO_API_KEY` | Edge Function secret | Server-only mail API key for temporary credentials and recovery |
| `BREVO_SENDER_EMAIL` | Edge Function secret | Sender address verified in Brevo |
| `PASSWORD_RECOVERY_SECRET` | Edge Function secret | Dedicated base64url-encoded 32 random bytes; never an app or JWT key |
| `BREVO_SENDER_NAME`, `COTS_LOGO_URL`, `COTS_APP_URL`, `TEMPORARY_PASSWORD_HOURS` | Edge Function secrets (optional) | Email branding and temporary-password lifetime |

Edge Function secrets are listed in `supabase/functions/.env.example`. Only public
client keys belong in an app build; keep service-role keys, database passwords,
Brevo/SMTP keys, user credentials, and signing keys out of source control
(`.env` files are git-ignored).

## Database setup

All schema, security rules, scheduled jobs, and functions are in `supabase/`:
`migrations/` (schema, row-level security, RPCs, pg_cron jobs, Realtime),
`functions/` (Edge Functions), `templates/` (auth emails), and
`tests/database/` (pgTAP tests). Running Flutter never changes the database.

**Safe local validation**

The accepted validation used disposable copies, all **49 migrations** and all
**43 pgTAP files** with the existing authorized local privileged harness.
[LOCAL_VALIDATION.md](docs/LOCAL_VALIDATION.md) preserves that procedure and the
earlier records. Current F2-F6 runtime checks are stopped: loopback client URLs
did not establish network isolation, and the effective firewall rules did not
establish protection from external devices. No firewall modification, separate
Compose environment or further infrastructure investigation is authorized here.
Do not repeat completed regression suites for these documentation-only changes.

Do not use tool/db_reset_and_test_local_pinned.bat or tool/local_test_ports.cjs
as the release validation procedure. The old helper excludes native Auth,
uses stop --no-backup, deletes its configuration backup on restore and can reach
DONE after failures. It is not the method behind the accepted results.

**Hosted rollout requires separate approval**

This README does not authorize linking, migration pushes, secret changes or
function deployments. The [release preparation plan](docs/RELEASE_PREPARATION.md)
requires target verification, restorable backups and coordinated rollout of the
three December migrations, recovery/admin functions and compatible client. Verify
the actual target history first; do not apply all 49 migrations blindly. Keep
the five November 26 migrations in source control; the accepted baseline says
they are already deployed, not that they should be reapplied.

Historical setup notes: [Step 1](docs/SUPABASE_STEP1.md),
[Step 2](docs/SUPABASE_STEP2.md), [device verification](docs/DEVICE_VERIFICATION.md).
Historical hosted commands are not the current approved rollout procedure.

## Accepted local validation - 2026-12-11

| Check | Result |
| --- | --- |
| Flutter full suite | 580 passed, 0 failed |
| pgTAP | 1,161 assertions across all 43 files passed, 0 failed |
| Migration replay | All 49 migrations applied locally |
| Edge Function unit tests | 36 passed, 0 failed |
| Affected Edge entrypoint type checks | Both passed |
| Combined Phase 1A/1B native Auth integration | Passed: 2 root tests, all 8 Phase 1B steps; 0 failed/skipped |
| New native provisioning regression | All 7 subtests passed |
| F1 Administrator-handler failure path | Passed after the targeted database correction |
| F2-F6 runtime verification | BLOCKED by local network isolation; not executed |
| F7 older APK | Deferred to final APK acceptance; no binary result claimed |
| Flutter analyzer | 0 errors, 0 warnings, 29 informational notices |

These are accepted prior local results, not suites rerun during Stage 1 on
2026-12-12. The earlier clean run passed 48 migrations and 1,121 assertions across
42 files; F1 added one migration, 40 pgTAP assertions and the native provisioning
regression. Historical Phase 1A/1B records and v1.0.3 release notes are retained.

Reference commands for a separately authorized source copy with cached
dependencies (not instructions to rerun the unchanged baseline during Stage 1):

~~~powershell
flutter pub get --offline
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub --dart-define=USE_FIREBASE=true --reporter expanded
~~~

The Firebase rollback flag supports legacy fixtures; it does not replace
Supabase provider/service/storage tests or native Auth integration. The runbook
covers Deno, pgTAP and local Auth targeting. Phone acceptance, deployed Edge
gateway, live mail and hosted permissions remain separate release checks.

## Compatibility and known limitations

- Protocol-2 clients can fail closed against an older backend. Older APKs retain
  the forced-password retry limitation; their legacy recovery logger is rejected
  after hardening and cannot certify reset audits. Upgrade pending users and
  coordinate backend endpoints before reopening provisioning.
- F1 handles the actual Auth v2.197.0 server-metadata UPDATE after user/profile
  insertion, in the same native transaction. Marked accounts become restricted
  before credential registration; missing current issuance/completion evidence
  fails closed. Genuine completed accounts are not re-locked by unrelated updates.
  Failed initial registration remains restricted/unknown and needs authorized
  Administrator reconciliation; ordinary Resend requires a registered issuance.
  Uncertain reissue remains fenced. Quiesce workers before reconciliation; never
  clear restrictions or fabricate witnesses to unblock an account.
- Registration audit text currently says credentials were emailed before the
  mail API is called. Treat it as issuance history, not delivery evidence. HTTP
  502 reports email submission failure and the UI offers Resend for registered
  accounts. Even email_sent=true means provider acknowledgement, not inbox
  delivery. No delivery subsystem or SQL audit wording was changed here.
- Restrictive public-table/Storage policies are present. Profile-photo signed
  URLs last one hour; existing URLs remain usable until expiry. New URL creation
  and authenticated Storage access need focused pending-account checks. Do not
  promise instant revocation of already-issued links.
- The app uses Realtime Postgres Changes for notifications. General RLS tests do
  not certify every live subscription/event, including deletion behavior.
- The previously exposed Brevo API credential requires separately approved
  replacement/revocation before release email acceptance. No live credential was
  rotated or checked during preparation. See the controlled release plan.
- Worker interruption after Auth commits but before durable recovery
  confirmation can leave a missing success audit. Uncertain work is not promoted
  to success from password/hash differences. Historical audit rows are preserved.
- Phases 1C/1D remain paused. Broad automation is deferred; a confirmed
  authorization bypass or unmet mandatory requirement must stop release review.

The [focused verification record and historical plan](docs/RELEASE_FOCUSED_VERIFICATION_PLAN.md)
distinguishes F1 PASS from F2-F6 BLOCKED and F7 deferred. No manual results are invented.

## APK and submission preparation

A future APK must come from the approved frozen source revision, retain the
approved signing identity, and be checked for version, signature and checksum.
Publish it as a separately approved release asset, not a Git-tracked build file.
No APK was rebuilt/published during stabilization. Historical v1.0.3 release
notes remain historical; they must not be relabeled as this release.

The [controlled release plan and final APK checklist](docs/RELEASE_PREPARATION.md)
covers GitHub finalization, target-history verification, backups, Brevo rotation,
the necessary backend rollout, signing compatibility, final device/email checks
and role demonstrations. All release actions require separate approval.

Submission deliverables still need completion or verification: System User Manual
PDF, Feature Implementation Evidence, a demonstration video covering all roles,
a hosted landing page with a functional final APK download, designated evaluator
accounts supplied privately, and the final LMS package. No delivery link is
invented here. Optional automation, delivery tracking, URL revocation architecture
and harmless analyzer infos are deferred.

## Project layout

| Directory | Contents |
| --- | --- |
| `lib/features/` | Authentication and Diver, Expert, and Administrator screens |
| `lib/models/`, `lib/services/`, `lib/providers/` | Data models, backend integrations, and application state |
| `lib/core/`, `lib/widgets/` | Shared configuration, themes, and UI components |
| `assets/` | Images, ONNX models, and monitoring-site map data |
| `supabase/` | Migrations, policies, Edge Functions, email templates, and database tests |
| `test/` | Flutter unit and widget tests |
| `promotional-website/` | Landing page (product showcase and APK download) |
| `docs/`, `tool/`, `scripts/` | Setup documentation and development utilities |
