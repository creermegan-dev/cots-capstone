# Focused release verification: current status and historical plan

## Submission preparation status - 2026-12-12

Scope is the academic capstone's existing required features. No additional
testing infrastructure or broad Phase 1C/1D implementation is planned.

| Case | Current result | Evidence boundary |
| --- | --- | --- |
| F1 creation / registration failure | PASS, locally resolved | New metadata-update migration, 40 added pgTAP assertions, seven native provisioning subtests and unchanged Administrator-handler failure path passed |
| F2 partial-account access | BLOCKED | No runtime execution in the later essential-check attempt |
| F3 Administrator reconciliation | BLOCKED | No new accounts reconciled; no automated repair requested |
| F4 Storage / new signed URLs | BLOCKED | No object or signed-URL runtime result claimed |
| F5 Realtime visibility | BLOCKED | No live subscription/event result claimed |
| F6 email submission failure | BLOCKED | No new runtime mail result; no real email sent |
| F7 older APK | Deferred | Prioritize final APK acceptance; no safe older-binary result claimed |

The current accepted baseline is 49 migrations, 1,161 assertions across 43 pgTAP
files, 580 Flutter tests, 36 Edge unit tests, both entrypoint type checks, combined
Phase 1A/1B native Auth and seven provisioning subtests. Analyzer: 0 errors and
warnings, 29 infos. These completed suites are not repeated for documentation edits.

F1 addresses Auth v2.197.0 applying the server-owned setup marker after inserting
the user/profile. The new AFTER UPDATE trigger establishes the restriction in
that native transaction; the shared read predicate fails closed without genuine
current issuance/witness/audit completion. It does not repair historical accounts
or clear ambiguous restrictions. All earlier migrations remain unchanged.

F2-F6 stopped at the required isolation preflight: published ports were not
loopback-only, and effective Windows Firewall rules did not establish protection
from external devices. The stack is stopped. No firewall change, Compose stack or
further infrastructure investigation is authorized. This is a local verification
constraint, not a newly demonstrated COTS Monitor authorization bypass.

Carry essential acceptance to the separately approved final backend/device
checks in [RELEASE_PREPARATION.md](RELEASE_PREPARATION.md), without claiming blocked
checks passed. Confirmed mandatory defects require the smallest separately
approved correction. Automated reconciliation, advanced delivery tracking and
immediate URL revocation remain deferred. Use only sanitized evidence; raw
diagnostic signing material must never be published.

## Historical plan prepared before F1 validation

Prepared 2026-12-11. **PLAN ONLY: these cases were not executed during
metadata/documentation stabilization.** No new functionality, security policy,
privilege, Auth setting or production action is authorized. Phases 1C/1D remain
paused unless focused checks reveal a confirmed bypass or mandatory gap.

## Existing evidence and feasibility

Accepted baseline: 580 Flutter tests, 1,121 pgTAP assertions across 42 files,
36 Edge unit tests, all 48 migrations, both entrypoint type checks and combined
Phase 1A/1B native Auth integration passed. Analyzer: 0 errors/warnings, 29 infos.
step37 checks general pending-account RLS denial, not every actual transport or
the complete admin Edge provisioning failure path.

A read-only Docker inventory during stabilization found DB, Auth v2.197.0,
PostgREST, Storage v1.88.0, Realtime v2.151.3, gateway and local mail running for
the disposable project cots-validation-20261211-33174bcb. Clients use loopback
API 44321 / DB 44322. Recheck before execution. No services were changed for this
plan. Published ports are not loopback-only; use a trusted isolated host/network.

| Case | Feasible with existing environment? | Status |
| --- | --- | --- |
| F1 Auth creation / registration failure | Native local APIs/SQL available; full Edge failure path needs a temporary local harness | Planned |
| F2 Restricted partial accounts | Local API/DB available, with explicit trusted-device fixtures | Planned |
| F3 Administrator reconciliation | Existing server RPCs available; needs controlled synthetic rehearsal and quiescence | Planned |
| F4 Storage / signed URL minting | Existing local Storage/API available | Planned |
| F5 Realtime visibility | Existing local Realtime; use cached client tooling or report missing cache | Planned |
| F6 Mail failure / audit wording | Static discrepancy confirmed; runtime reproduction needs intercepted local mail/fetch | Static review only |
| F7 Existing APK | Source matrix available; no local APK inspected or install/build approved | Binary verification blocked |

Follow [the local runbook](LOCAL_VALIDATION.md). Existing privileged connections
are for harness/fixture setup only. Negative checks must use actual restricted
authenticated sessions, never service_role. Keep credentials and signed URLs in
memory; retain only sanitized outcomes and synthetic fixture identifiers.

## F1 - Auth creation followed by failed restriction registration

Create a fresh synthetic nonprivileged account through local Auth with the
server-owned cots_forced_password_setup=true metadata. Before registration,
inspect its generated profile through the existing authorized fixture connection.
Submit an invalid registration request, such as an invalid lifetime, so the real
RPC rejects it. Do not change a function, grant or policy to cause the failure.

Expected: Auth/profile exist, must_change_password=true, no issuance or successful
registration audit was committed, and no privileged role was assigned. Failure
of the separate registration transaction must not silently authorize the profile.
Use F2 to test denial rather than infer it solely from the flag.

This models the inter-transaction state. Full endpoint proof requires the
UNCHANGED admin function in a temporary local Deno/Edge harness that intercepts
only the fixture's registration response. Restrict traffic to local APIs and
intercept mail before any Brevo request. Such a harness is not implemented or
executed during stabilization. Missing runtime/cache is a blocker, not permission
to install packages or modify application code.

## F2 - Partially provisioned accounts remain restricted

Use F1's unregistered account, a registered-pending account and a completed
positive control. Establish explicit trusted-device evidence with existing local
fixture methods, so device denial cannot masquerade as password-restriction
protection. Hold native passwords/tokens only in test memory.

Expected for the partial account: account_status reports the mandatory restriction
and unknown completion state; completion cannot clear it without a genuine current
issuance/witness. Authenticated public data reads/writes remain denied. Repeat
for the registered-pending state. Completed controls must succeed only on their
authorized data. Existing client tests cover malformed/unavailable status and
memory-only restricted sessions; do not persist restricted credentials to test it.

## F3 - Reconciliation of interrupted provisioning

This is an operational rehearsal with synthetic identities, not an auto-repair
feature or production command recipe. Quiesce the responsible worker and verify
no earlier password operation remains in flight. Inspect the same Auth user,
profile, issuance/fence and audit history without copying credential material.
Confirm the approved active Administrator identity.

For a genuinely unregistered initial account, an approved server-side operator
can rehearse fresh native Administrator replacement followed by existing v2
initial registration ONLY after observed native success. Keep the profile
restricted throughout. For an existing issuance, follow the existing begin-reissue
fence, acknowledged native replacement and v2 registration with the exact fence.
Never overwrite an existing issuance with an unfenced legacy registration.

On uncertain Auth response or failed registration, retain restrictions and any
fence. No timeout release or password-hash inference is allowed. Verify a fresh
issuance rejects old evidence and supports normal subsequent completion. Normal
UI Resend is not a repair for missing initial registration. Document operator
escalation; do not imply a supported one-click path. Never rewrite/delete history
or falsely backfill an audit entry.

## F4 - Restricted Storage access and new signed URLs

Use existing fixture-only privileges to prepare real private test objects owned
by pending/completed identities. Assert with restricted trusted JWTs, not the
fixture service key. Exercise authenticated download/list/upload/delete and new
createSignedUrl calls on evidence/profile buckets. Include own-object,
other-user, anonymous and completed positive controls.

Expected: pending users cannot use the protected data surface or mint new signed
URLs; completed users retain only normal authorized access. A missing object,
bad path or untrusted device alone is not proof that password restrictions work.

Separately demonstrate the declared capability limitation: a URL issued while
authorized can remain usable until expiry. Use a short-lived synthetic URL rather
than a one-hour blocking sleep; do not change the app TTL or system clock. The
app's profile-photo URL lasts one hour. Later profile/JWT restrictions do not
promise instant revocation of an existing URL. Evidence images use authenticated
downloads. Never record the URL itself in evidence.

## F5 - Realtime subscriptions and event visibility

Subscribe through the actual local WebSocket service with partial, registered-
pending and completed-control sessions. Generate only harmless synthetic
notification fixtures through the authorized local fixture writer. Check
INSERT/UPDATE, recipient isolation, reconnect/refresh, and DELETE separately.
Inspect payloads without logging private fields.

Expected: pending accounts receive no protected row contents; completed accounts
receive only authorized recipient information. The app uses Postgres Changes,
not Broadcast/Presence, so adding realtime.messages policies is not automatically
required. Its callback triggers an authorized reload instead of rendering the
incoming row payload directly.

Do not assume DELETE behaves like INSERT/UPDATE. Supabase documents special
DELETE/RLS behavior, including primary-key-only old records under RLS. Record
whether the actual version exposes only a deletion identifier or protected
contents. Evaluate identifier-only behavior against the release requirement;
do not misreport it as a full-row leak. Protected content visible to an
unauthorized identity is an immediate stop condition.

## F6 - Email submission failure versus audit wording

Static review confirms that register_temporary_credentials_v2 writes an
account_created_by_admin/temporary_password_reissued event with emailed wording
BEFORE admin-create-user calls the mail API. Reproduce rejection and uncertainty
only in a temporary local harness with intercepted mail fetch. Do not call live
Brevo, retain the generated password or change the implementation.

Expected after registration/mail rejection: account remains pending, issuance
and expiry exist, HTTP 502 reports email_sent=false, and the existing UI shows
warning/Resend for registered accounts. The earlier audit is issuance history,
not delivery proof. Even mail API acceptance does not establish inbox delivery.
Preserve the observed wording; do not rewrite SQL/history or fabricate a delivery
receipt to make a check pass. A delivery outbox/callback system is deferred.
Submission documentation must disclose the limitation or obtain approval for a
separately scoped future wording correction through a new migration.

## F7 - Existing APK compatibility

Static findings: protocol-2 clients require compatible endpoint/status behavior;
older APKs retain the retry bug and their legacy logger cannot certify recovery
success after hardening. An updated database must not retain an old unfenced
admin provisioning worker. Pending users need the compatible app.

No existing local APK was inspected. None is built/installed by this task.
An old binary may point directly at production and may not support retargeting;
do not launch it as a supposedly local test. Version/signature/install/update
acceptance needs the actual artifact, verified safe targeting and separate
approval. No hosted download availability or manual result is claimed.

## Release classification and stop rules

- Before deployment: F1/F2 denial, operational F3 rehearsal, F4/F5 actual
  transports and target prerequisites. Historical unmarked orphans need separate
  authorized target inventory/reconciliation.
- Before submission: truthful F6 claims, consistent version/team, reproducible
  evidence and remaining actual device/deliverable acceptance.
- Deferred: automatic provisioning repair, delivery tracking/outbox, stronger
  immediate URL revocation and broad Phase 1C/1D implementation.

Stop on a confirmed authorization bypass, uncertain/nonlocal target, unexpected
mutation, integrity mismatch or failed security assertion. Preserve sanitized
evidence and report it; do not implement fixes or weaken checks. Known delivery
and capability-expiry limitations are not new test passes. No planned check is
marked completed merely because the accepted general suite passed.

References: [Storage access control](https://supabase.com/docs/guides/storage/security/access-control),
[Realtime Postgres Changes](https://supabase.com/docs/guides/realtime/postgres-changes).
