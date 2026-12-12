# Safe isolated local validation

## Current submission status - 2026-12-12

This is a retained validation runbook, not authorization for more infrastructure
work. The accepted current baseline is **49 migrations, 43 pgTAP files / 1,161
assertions, 580 Flutter tests, 36 Edge unit tests, both entrypoint type checks,
combined Phase 1A/1B native Auth, seven new provisioning subtests and F1 PASS**.
Analysis remains **0 errors, 0 warnings and 29 informational notices**.

F2-F6 runtime verification is **BLOCKED**. CLI-published ports were not loopback
only; the active Public Windows Firewall profile had a Docker-backend inbound
TCP allow rule for any port/remote address, with no applicable overriding block
identified. External-device isolation was not established. The attempted stack
was stopped before application migrations or account checks. F7 is deferred to
final APK acceptance. No application bypass was demonstrated by this setup issue.

Do not change firewall settings, create a separate Compose stack, investigate
further local infrastructure, or repeat the accepted regression suites for Stage 1
documentation edits. Essential checks remain for separately approved final
backend/device acceptance in [RELEASE_PREPARATION.md](RELEASE_PREPARATION.md).

The previous 48-migration / 42-file / 1,121-assertion clean run below is historical;
the targeted F1 validation added one migration and 40 assertions. Historical
records and backup-provenance exceptions remain preserved. Use only sanitized
reports: raw diagnostic archives include exposed disposable signing material and
must never be copied into the repository or published.

Release-stabilization runbook, 2026-12-11. This document authorizes no production
actions. Phases 1C/1D remain paused. Focused cases are specified separately in
[the verification plan](RELEASE_FOCUSED_VERIFICATION_PLAN.md).

## Prerequisites and accepted evidence

Use existing Docker Desktop/Linux Engine, Supabase CLI **3.0.0**, Deno **2.9.9**,
Flutter/Dart and cached dependencies. Do not install or upgrade tools implicitly.
Phase 1B needs a PostgreSQL client: the accepted Windows run used the existing
container psql through a temporary adapter, not a PostgreSQL installation.
An audited portable adapter/runner is not yet included in this repository;
see [release preparation](RELEASE_PREPARATION.md).

Earlier accepted clean local results: all 48 migrations, 42 pgTAP files / 1,121 assertions,
580 Flutter tests, 36 Edge unit tests, both entrypoint type checks and combined
native Auth integration passed. Analysis: 0 errors/warnings, 29 infos. Native
versions were PostgreSQL 15.19 and Auth v2.197.0. These results do not certify
hosted behavior, live mail, deployed Edge gateway behavior or phone acceptance.

Machine-local provenance remains outside Git:

- `C:\dev\COTS-Final-Validation-20261211-a71e4c\evidence`
- `C:\dev\COTS-Local-Validation-20261211-33174bcb\harness`

These paths are provenance references, not public links or portable dependencies.
Metadata-only rerun evidence is retained in the external stabilization workspace.

## Establish isolation before running anything

The following procedure documents the accepted method for a separately approved
environment. It is not permission to resume the currently blocked local checks.
CLI 3.0.0 supports `auth.jwt_secret` and `auth.signing_keys_path`; the latter reads
a JWK array. Runtime output variables are not interchangeable with those settings.
The user accepted the CLI's standard fixed local DB password for synthetic local
testing only. An API signature check must handle the configured algorithm: the
prior anon/service JWTs were ES256 and matched their fresh public key; an HS256-only
failure was not evidence of reused API credentials. No credential values belong
in logs. Configuration consistency alone does not prove network isolation.

1. Create a disposable workspace outside the original repository. Copy current
   Dart application, test and utility sources; assets; pubspec.yaml/pubspec.lock;
   analysis_options.yaml; migrations/tests/functions; and email templates.
   Verify source-copy hashes. Exclude .git, actual .env files, .temp/.branches,
   linked project refs, backups, signing keys, credentials and build/cache output.
   Include safe .env.example files only after deliberate review.
2. Modify only disposable configuration: use a unique local project_id and
   verified available ports. The accepted setup used API 44321, DB 44322,
   shadow 44320, mail UI 44324, SMTP 44325 and POP3 44326. Reserve other configured
   443xx ports too. Auth fixtures accept API 54321/44321 and DB 54322/44322,
   not arbitrary ports. If another project occupies them, stop.
3. Clear inherited PG*, SUPABASE_*, COTS_LOCAL_*, DOCKER_* and proxy overrides
   in the CHILD environment. Explicitly select the local Docker Linux endpoint.
   Do not change permanent user environment or Git/Windows security settings.
4. Start the required disposable DB, Auth, gateway, PostgREST, Storage, Realtime
   and local mail services. DB-only startup cannot validate native Auth.
   Do not use the old port helper or `stop --no-backup`.
5. Verify project_id, absence of linked metadata, exact container ID, mappings,
   API origin, database and connection identity before every reset/test command.
   CLI status contains credentials: capture privately, validate in memory and
   redact before saving. Never print secrets or a credential-bearing URI.
6. For the existing 443xx setup, require API `http://127.0.0.1:44321` and host DB
   port 44322. Docker may publish on all interfaces; loopback clients do not
   prove loopback-only listeners. Use a trusted isolated host/network. No
   listener/firewall change is authorized by this document.

## Clean migrations and pgTAP

Only after verifying the local target, run the pinned CLI executable with the
explicit disposable workdir and `db reset --no-seed`. Do not use --linked,
--remote, a hosted URL/project ref or arbitrary connection overrides. Stop on
failure; never test stale/partially migrated state. For the current source,
verify all 49 exact versions
in supabase_migrations.schema_migrations before proceeding.

The ordinary postgres login in the validated image is not a superuser. Native
Auth fixtures require `SET SESSION AUTHORIZATION supabase_auth_admin`. Use only
the PRE-EXISTING authorized LOCAL supabase_admin connection for the pgTAP harness.
Confirm session_user=current_user=supabase_admin, database=postgres, address
127.0.0.1 and internal port 5432 in the pinned DB container; confirm host mapping
44322. Do not change grants, passwords, role membership or authentication/HBA.
If an authorized privileged connection is unavailable, stop and report it.

The accepted runner used cached `public.ecr.aws/supabase/pg_prove:3.36` with
--pull=never, the pinned DB container's network namespace, internal loopback:5432
and a read-only fixture mount. For the current source, enumerate and pass all **43 individual .test.sql
paths**. Directory recursion previously returned NOTESTS despite exit zero.
Require exit zero, `Files=43, Tests=1161` and `Result: PASS`.
The historical 48-migration run required `Files=42, Tests=1121`; do not confuse
that earlier result with the accepted post-F1 total.

Fixtures switch to their restricted roles for authorization assertions. Do not
run tested operations as the harness superuser. Compare role attributes and
memberships before/after. Preserve redacted logs and hashes outside the original
repository. Retain previous backups and append-only test history. A complete
authorized local reset establishes clean state; partial corrective mutations do
not substitute for a successful migration replay.

## Flutter checks in the isolated source copy

Include both tool/*.dart utilities so analysis covers the full original source.
Use existing cached dependencies and confirm pubspec.lock remains unchanged:

```powershell
flutter pub get --offline
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub --dart-define=USE_FIREBASE=true --reporter expanded
```

Count infos separately; --no-fatal-infos does not mean zero findings. The Firebase
flag supports legacy fixtures and does not replace Supabase provider/service
tests or real Auth coverage.

## Edge unit tests and type checks

Use installed Deno 2.9.9. Cached-only resolution avoids silently fetching
dependencies; report missing tooling/cache instead of installing software.

```powershell
deno test --cached-only --no-prompt supabase/functions/_shared/temporary_credentials_test.ts supabase/functions/admin-create-user/issuance.test.ts supabase/functions/password-recovery/recovery.test.ts supabase/functions/password-recovery/transport.test.ts supabase/functions/_shared/evidence_image_test.ts
deno check --cached-only supabase/functions/password-recovery/index.ts supabase/functions/admin-create-user/index.ts
```

The accepted total is 36: 31 Phase 1A/1B cases plus five evidence-image tests.

## Real local Auth integration

First verify the actual Auth image/event contract, native database login,
database audit writes, permissions and committed migrations. Load local keys
privately from verified status into a child only; never source a production .env.

```text
COTS_LOCAL_AUTH_INTEGRATION=1
COTS_LOCAL_SUPABASE_URL=http://127.0.0.1:44321
COTS_LOCAL_DB_URL=<verified-local-URI-held-privately>
COTS_LOCAL_ANON_KEY=<disposable-local-public-key>
COTS_LOCAL_SERVICE_ROLE_KEY=<disposable-local-service-key>
```

Phase 1B invokes psql by name. Supply an existing authorized client or reviewed
temporary container adapter through the CHILD PATH. Pin the adapter to the local
Docker endpoint, exact container ID and internal loopback. Auth fixture SQL must
use ordinary non-superuser postgres, not the privileged pgTAP harness login.
Verify session_user/current_user/database/address/port before fixture operations.

Run Deno test with --no-prompt --fail-fast, env/read permissions, --allow-run
scoped to the exact psql adapter and --allow-net=127.0.0.1:44321. Pass both:

- supabase/functions/password-recovery/auth.integration.test.ts
- supabase/functions/admin-create-user/auth.integration.test.ts

Require **2 root tests, all 8 Phase 1B steps, 0 failed and 0 skipped/ignored**.
Tests guard origins/redirects and capture mail in memory. Verify actual profile
restrictions, current witnesses and unique linked audits after the run: HTTP 204
alone is not completion evidence. Only the disposable database may receive the
synthetic users, temporary failure constraints and fixture state.

The separately accepted native provisioning suite is
`supabase/functions/admin-create-user/provisioning_restriction.integration.test.ts`:
all seven subtests passed during F1 validation. It is distinct from the combined
two-suite result and from the 36 Edge unit tests. No integration suite was rerun
during documentation preparation.

## Stop and preserve evidence

Stop on failed migration/assertion, uncertain target, unexpected mutation,
integrity mismatch or confirmed authorization bypass. Do not weaken assertions
or grant privileges as a shortcut. Preserve exact commands, versions, hashes and
redacted logs. Never log passwords, OTPs, proofs, signed URLs, tokens, credential
fingerprints or server secrets. Recheck original source, migrations, functions,
tests and backups afterward. Record inaccessible files explicitly. Current
readability cannot certify reconstructed historical backup provenance.
