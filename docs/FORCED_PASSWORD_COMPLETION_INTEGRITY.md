# Phase 1B — forced password change completion integrity

## Submission preparation addendum - 2026-12-12

Accepted post-F1 LOCAL results: **49 migrations; 1,161 pgTAP assertions across
43 files; 580 Flutter tests; 36 Edge unit tests; both entrypoint type checks;
combined Phase 1A/1B native Auth; all seven provisioning regression subtests; F1
through the unchanged Administrator handler PASS**. Analysis: **0 errors,
0 warnings, 29 informational notices**. These suites were not rerun for Stage 1.

The additional `20261211000100_admin_setup_marker_restriction.sql` observes the
actual server-owned metadata UPDATE after native Auth user/profile insertion,
establishing the restriction in that same transaction. Marked accounts without
genuine current issuance/witness/audit completion fail closed; unrelated metadata
updates do not re-lock genuinely completed accounts. Existing completion fencing,
retry semantics, trusted-device checks and audit history are retained. No earlier
migration or application implementation was changed for documentation preparation.

F2-F6 runtime verification is BLOCKED by local network isolation. The attempted
stack is stopped; no new runtime access, Storage, Realtime or email result is
claimed. F7 is deferred to final APK acceptance. Do not expand into broad Phase
1C/1D work or automated reconciliation. Ambiguous historical accounts require
approved operator review, not automatic unlocking.

Follow [the controlled release plan](RELEASE_PREPARATION.md): verify target history,
back up state, replace/revoke the exposed Brevo API credential with approval,
coordinate the three December migrations and compatible functions/client, then
perform actual role/device/email acceptance. No release action is executed here.
Use sanitized reports only. Earlier results and backup-provenance notes below
remain historical records.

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


Local implementation on `fix/confidence-threshold-85`, December 10, 2026.
No deployment, production access, secret changes, commit, push, or APK build.

## Problem and protocol

Previously, `AuthProvider.replaceTemporaryPassword` performed native Auth
replacement, `complete_password_change`, and profile loading as one UI action.
An RPC failure after a committed Auth replacement left the form requesting the
invalidated temporary password. The old completion RPC also treated password
hash inequality as evidence and could clear a flag without a credential record.

The new protocol separates replacement, completion, and profile loading:

1. Each temporary credential issuance has a cryptographically random UUID and
   a server-time evidence boundary. Existing pending issuances get a new boundary
   at migration; historical events are not imported as evidence.
2. Native Auth validates the password, MFA, current-password and reauthentication
   requirements. The existing native user endpoint is retained.
3. A trigger accepts only newly inserted native `user_updated_password` events
   from database login `supabase_auth_admin`. It checks actor, current issuance,
   issuance-time session eligibility, expiry and reissue fence. It stores only
   issuance/user/event UUIDs and timestamps, never credentials or fingerprints.
4. The witness is inserted in the Auth transaction. Trigger failure aborts the
   password update; a rolled-back update cannot leave completion evidence.
5. `account_status` protocol 2 exposes `replacement_required`,
   `ready_to_complete`, `reissuing`, `expired`, `completed`, or `unknown`.
6. `complete_temporary_password_change(issuance)` requires a trusted, live,
   active nonprivileged session, AAL2 if the account has verified MFA factors,
   and a genuine witness for the current issuance. One transaction clears the
   restriction, records completion, and writes one uniquely keyed activity event.
   Repeated/concurrent calls are idempotent. The old void RPC delegates to it.
7. Lost responses are reconciled through status and completion only. A timely
   witness remains completable after the temporary credential expiry. Unused,
   expired credentials remain restricted and are banned by the expiry job.

No password hash inequality, client flag, generic activity event, ordinary
`user_modified` event, or historical native event can substitute for a witness.
This proves a genuine user replacement during the current issuance. It does
not label every such replacement as an email recovery: Phase 1A receipts remain
the only authority for successful `password_reset` activity events.

## Verified source contract and unverified runtime prerequisites

The reviewed versioned source is Supabase Auth **v2.197.0**:

- [UserUpdate](https://github.com/supabase/auth/blob/v2.197.0/internal/api/user.go)
  validates native requirements and emits `user_updated_password` after
  `UpdatePassword` inside the transaction.
- [AdminUserUpdate](https://github.com/supabase/auth/blob/v2.197.0/internal/api/admin.go)
  emits `user_modified`, with target `traits.user_id`, rather than the qualifying
  user-password action. Admin changes revoke the prior sessions.
- [User model](https://github.com/supabase/auth/blob/v2.197.0/internal/models/user.go)
  distinguishes password replacement from authentication-time bcrypt maintenance;
  the latter does not issue the qualifying password event. Native replacement
  removes other sessions and retains its caller's session.
- [Audit writer](https://github.com/supabase/auth/blob/v2.197.0/internal/models/audit_log_entry.go)
  writes the event on the same transaction unless Postgres audit storage is
  disabled. Actor/action are supplied by Auth, not user-editable metadata.
- [Supabase audit documentation](https://supabase.com/docs/guides/auth/audit-logs)
  confirms that database audit storage is optional. **Write audit logs to the
  database must be enabled.** External/dashboard-only logging is insufficient.
- The installed Dart `gotrue` 2.27.3 client captures the access token before the
  first await in password-only `updateUser`; an account switch cannot retarget
  that native request. Provider operation generations discard late results.

These are source-level findings, **not a claim that the local/hosted Auth image
was tested**. Before deployment, verify the actual Auth version, database login,
event payload, event timing, session behavior, MFA/current-password settings,
trigger permissions, and rollback behavior on a complete disposable local stack.
If any prerequisite differs, stop and adapt the design; do not introduce a hash
comparison or a synthetic event as a fallback.

## Reissue coordination and interruption policy

The Edge Function obtains `begin_temporary_credential_reissue` before calling the
native Administrator password endpoint, then registers the new issuance with
that exact fence after an acknowledged success. Concurrent reissues and account
completion are refused while fenced. Registration rotates the issuance UUID;
old witnesses remain private history and cannot authorize the new issuance.
New admin-created profiles are restricted at insertion using server-owned
`app_metadata`, before registration/email delivery can fail.

An uncertain Auth response, failed registration, or interrupted worker leaves
the fence intact. There is deliberately no timeout release or automatic retry
of a password write. Automatic distributed recovery cannot safely determine
whether an old native Auth request is still in flight. An Administrator must
quiesce that worker and reconcile the operation before a fresh coordinated
replacement/registration. No production repair command is supplied or executed.
An interrupted create before initial registration similarly stays restricted
and needs reconciliation; the normal resend endpoint requires a registered
issuance. Email failures after successful registration can use normal Resend.

Out-of-band native admin updates also fence a pending issuance, invalidating any
ready witness. Native `user_modified` events do not list changed fields, so this
conservatively includes metadata-only Administrator edits to pending accounts.
Direct privileged database maintenance must follow the coordinator or a reviewed
maintenance procedure. A database superuser/Auth database login is part of the
trusted server boundary, not an untrusted RPC caller.

## Transactions, locks, permissions and audit history

- Mutating paths use **Auth user row → temporary credential → witness → profile /
  activity event** ordering. The witness trigger runs after native Auth already
  owns the user update lock. Admin fencing, registration, completion and expiry
  also acquire the Auth user first. Expiry discovers candidates without taking
  credential locks, then locks/rechecks each candidate in order.
- The trigger functions use a fixed empty search path, are not callable by
  application/service REST roles, and validate `session_user` rather than the
  SECURITY DEFINER owner. Native Auth can fire the trigger but cannot use its
  trigger function as a general RPC. Runtime trigger execution/ownership must
  still be verified on the target stack.
- Completion checks both existing trusted-device evidence and the actual live
  Auth session. JWT expiry continues to be enforced by Supabase/PostgREST. As
  with normal authenticated requests, revocation concurrent with an already
  authorized in-flight request is not a promise of cancellation.
- A unique issuance column on `audit_events` plus a witness guard prevents a
  different activity entry point from fabricating `temporary_password_replaced`.
  The legacy completion wrapper cannot clear missing-record or unwitnessed
  restrictions. Phase 1A's recovery guard and both logging RPC protections remain
  unchanged. Existing history is not updated/deleted/backfilled.
- Restrictive policies compose with existing public-table and Storage RLS so
  pending accounts cannot bypass the REST pre-request gate via those surfaces.
  Existing ownership, role, active-account and device rules are retained.
- No new path deliberately takes a credential lock before an Auth user lock.
  Source review does not prove deadlock freedom against every native Auth
  operation; real concurrent Auth/cron/reissue/refresh testing remains required.

## Flutter session and UI behavior

- New or unclassified serialized sessions are buffered in memory. Restricted or
  unknown sessions are deleted from persistent session storage. Only authoritative
  completed status plus an active loaded profile authorizes normal persistence.
- Authorization is tied to user and session identity; a new session/account must
  be classified again. Serialized writes and generation invalidation prevent
  queued refresh writes from resurrecting a cleared session.
- Remember Me for normal authorized sessions retains its previous behavior.
  Session-only sign-in is discarded on next startup; device secrets and remembered
  email remain separate. Old persisted sessions have no approval marker and
  require one fresh sign-in after upgrade.
- Restricted sessions do not survive a process restart. Sign in with the new
  password after an interrupted successful replacement; server status supplies
  the completion-only UI. No password, credential hash or retry token is stored.
- Missing/malformed/unavailable account status fails closed. Cached Supabase
  profiles cannot authorize an offline restart without status confirmation.
  If status was confirmed and only the profile fetch fails, profile retry remains
  separate from replacement/completion. Firebase paths are unchanged.
- Concurrent submits are refused. Sign-out, account switching, session expiry,
  refresh/user-updated events and disposal cannot apply an old operation's result
  to a new session. Confirmed or uncertain replacement removes credential entry
  from the retry flow. Both phone and desktop layouts have enlarged-text tests.

## Files and backups

Existing files modified (all backed up and SHA-256 verified **before** editing):

- `lib/models/account_status.dart`
- `lib/core/secure_supabase_local_storage.dart`
- `lib/services/supabase_auth_service.dart`
- `lib/providers/auth_provider.dart`
- `lib/features/auth/force_password_change_screen.dart`
- `test/device_verification_flow_test.dart`
- `test/admin_accounts_test.dart`
- `test/remember_me_test.dart`
- `supabase/functions/admin-create-user/index.ts`
- `supabase/tests/database/step32_admin_created_accounts.test.sql`
- `supabase/tests/database/step33_realtime_notifications.test.sql`

New implementation/tests/documentation:

- `supabase/migrations/20261210000200_forced_password_completion_integrity.sql`
- `supabase/tests/database/step37_forced_password_completion.test.sql`
- `supabase/functions/admin-create-user/issuance.ts`
- `supabase/functions/admin-create-user/issuance.test.ts`
- `supabase/functions/admin-create-user/auth.integration.test.ts`
- `test/secure_supabase_local_storage_test.dart`
- This document.

Verified backups and SHA-256 manifest are in
`.backup_before_phase1b_20261210_070735/`, preserving original relative paths.
The additional Remember Me backup was verified before its later fixture update.
The timestamp `20261210000200` was checked unused before migration creation.
All **47 prior migration files (46 original + Phase 1A)** and the recorded Phase
1A files retain their pre-Phase-1B hashes. Existing backups were not deleted.
Validation logs in the backup directory are local artifacts, not submission files.

## Validation

Executed final results:

| Validation | Result |
| --- | --- |
| Affected Flutter tests, followed by full suite | 81 passed, 0 failed; then 580 passed, 0 failed |
| Flutter analysis | 0 errors, 0 warnings, 29 existing informational findings (exit 1) |
| Edge unit tests | 31 passed, 0 failed: 22 recovery, 3 credential helper, 6 new reissue |
| Edge type checks | Passed for admin endpoint, new tests/integration and recovery endpoint |
| Real Auth integration | 0 executed, 2 opt-in suites ignored |
| Existing/new pgTAP | Not executed; local tooling unavailable |

Logs and a machine-readable validation summary are stored in the backup directory.
The affected suite includes provider, auth mapping/signup, forced-password screens,
recovery screens/services, Remember Me and storage tests. The full run adds 19
Flutter tests over the 561 baseline. Initial failures were corrected before these
final runs; existing unrelated map-tile HTTP 400 diagnostics did not fail tests.

The new pgTAP regression suite covers no replacement/hash-only changes, generic
logging bypasses, forged/old/unrelated events, pre-issuance sessions, native-event
rollback, missing records, unauthorized/expired callers, duplicate events,
completion rollback/idempotency, reissue fencing and old-issuance replay, timely
witness expiry behavior, permissions and RLS. Existing step32/33 positive fixtures
now include explicit synthetic native events instead of relying on hash changes.
Synthetic SQL fixtures are not proof of genuine Auth behavior.

Docker, PostgreSQL and `psql` are unavailable on this machine. **No new or existing
pgTAP tests and no real Auth integration cases were executed.** Earlier 1,038
checks across 40 files remain a historical pre-Phase-1A baseline, not current
validation. The two opt-in Auth suites report ignored/skipped without local setup.

The new real Auth suite covers Administrator updates/reissue, native user event
provenance, native rollback when witness writing fails, completion rollback,
restart, concurrent/idempotent completion, expired credentials, and combined
Phase 1A/1B recovery. It accepts only loopback API ports 54321/44321 and database
ports 54322/44322, suppresses raw diagnostics, blocks redirects/external fetches,
and keeps fixture history in the disposable local DB. It uses temporary failure
constraints and removes only those test-created constraints in `finally`.

Once a complete disposable LOCAL stack and `psql` exist, run all migrations and
all pgTAP files locally, then explicitly opt into both Auth integration suites.
The older DB-only helper excludes Auth from startup; it alone cannot validate
native Auth. Preserve existing configuration/backups when choosing a local runner.

## Environment (placeholders only)

No new Phase 1B server secret is required. Existing Edge variables remain:

```text
SUPABASE_URL=<injected backend URL>
SUPABASE_ANON_KEY=<injected public key>
SUPABASE_SERVICE_ROLE_KEY=<injected server-only key>
BREVO_API_KEY=<server-only email API key>
BREVO_SENDER_EMAIL=<verified sender address>
TEMPORARY_PASSWORD_HOURS=72
PASSWORD_RECOVERY_SECRET=<existing Phase 1A dedicated server-only secret>
```

Optional branded-email variables remain `BREVO_SENDER_NAME`, `COTS_LOGO_URL` and
`COTS_APP_URL`. Do not move server secrets to Flutter or application logs.

Local integration only:

```text
COTS_LOCAL_AUTH_INTEGRATION=1
COTS_LOCAL_SUPABASE_URL=http://127.0.0.1:54321
COTS_LOCAL_DB_URL=postgresql://<local-user>:<local-password>@127.0.0.1:54322/postgres
COTS_LOCAL_ANON_KEY=<disposable local public key>
COTS_LOCAL_SERVICE_ROLE_KEY=<disposable local service key>
```

Run the suites with Deno permissions for env/read/run/network; the test's own
origin checks restrict HTTP to the local stack. Credentials go to `psql` through
its environment, not command-line arguments or printed diagnostics. Check native
database audit storage in the local Auth configuration before testing.

## Compatibility, deployment and rollback — approval still required

1. Keep deployment blocked until Phase 1A **and** Phase 1B pass all local database
   and real Auth tests on the intended Auth version/configuration. Test native
   MFA/current-password/reauthentication settings, clock differences, RLS,
   Realtime/Storage and concurrent Auth/expiry/reissue operations.
2. Inventory pending accounts and any old partial-success cases. This migration
   does not manufacture historical witnesses; users with an already changed
   password but no new witness need an approved recovery/reissue path.
3. During a separately approved rollout, pause admin create/resend operations.
   Apply Phase 1A first, then this new migration; never edit deployed migrations.
   Verify audit DB logging and trigger permissions, then deploy the coordinated
   admin endpoint and Phase 1A recovery endpoint together with their existing
   secrets. No live environment operation has been performed here.
4. Roll out the new client before reopening pending-account workflows. Protocol-2
   clients fail closed against older status payloads. Older APKs retain the
   hardened compatibility RPC but cannot recover from their original UI retry
   bug; upgrading pending users is required. Old admin endpoints cannot register
   an unfenced reissue and must not be left serving during the transition.
5. Perform approved smoke checks and monitor failed witnesses/fenced accounts
   without logging credentials. Only then reopen issuance workflows.

Rollback must preserve the secure database gate, witnesses and audit history.
Pause admin issuance/recovery workflows, retain restrictions, and prefer a new
forward repair migration. Do not restore the old hash-based completion RPC,
drop witness/audit history, automatically clear fences, or edit a deployed
migration. A client/Edge rollback is only acceptable with coordinated endpoints
and the secure compatibility wrapper retained; pending users may remain blocked
until a fixed client/protocol is available. There is no automatic safe rollback
of an already completed native password update.

Stop after local implementation/validation. Phase 1C requires separate approval.
