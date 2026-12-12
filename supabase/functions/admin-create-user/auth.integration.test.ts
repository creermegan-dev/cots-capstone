// Destructive fixtures in a disposable LOCAL stack only; never hosted Auth.
// Requires all migrations, psql, native Postgres audit logs enabled, and a
// Supabase Auth version matching the source contract documented in Phase 1B.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createBackend } from "../password-recovery/transport.ts";
import {
  createRecoveryHandler,
  randomReceipt,
  RecoveryCrypto,
} from "../password-recovery/recovery.ts";

const enabled = process.env.COTS_LOCAL_AUTH_INTEGRATION === "1";
test(
  "real local Auth: issuance, native witness, reissue, expiry, rollback, restart and Phase 1A/1B",
  { skip: !enabled },
  async (t) => {
    const origin = new URL(
      process.env.COTS_LOCAL_SUPABASE_URL ?? "http://127.0.0.1:54321",
    );
    const db = new URL(
      process.env.COTS_LOCAL_DB_URL ??
        "postgresql://postgres:postgres@127.0.0.1:54322/postgres",
    );
    for (const target of [origin, db]) {
      assert.ok(
        ["localhost", "127.0.0.1", "[::1]"].includes(target.hostname),
        "Loopback only",
      );
      assert.ok(!target.search && !target.hash, "No extra connection options");
    }
    assert.ok(
      origin.protocol === "http:" && ["54321", "44321"].includes(origin.port) &&
        origin.pathname === "/" && !origin.username && !origin.password,
    );
    assert.ok(
      db.protocol === "postgresql:" && ["54322", "44322"].includes(db.port) &&
        db.pathname === "/postgres",
    );
    const service = process.env.COTS_LOCAL_SERVICE_ROLE_KEY;
    const anon = process.env.COTS_LOCAL_ANON_KEY;
    assert.ok(
      service && anon,
      "Supply disposable local keys without printing them",
    );
    const localFetch =
      (async (input: RequestInfo | URL, init: RequestInit = {}) => {
        assert.equal(
          new URL(String(input)).origin,
          origin.origin,
          "External network forbidden",
        );
        return await fetch(input, { ...init, redirect: "error" });
      }) as typeof fetch;
    // Send SQL through stdin, never a password/token on a command line. Suppress
    // raw SQL errors, since upstream responses can contain sensitive values.
    const sql = (query: string): string => {
      const result = spawnSync(
        "psql",
        ["-X", "-qAt", "-v", "ON_ERROR_STOP=1"],
        {
          env: {
            ...process.env,
            PGHOST: db.hostname,
            PGPORT: db.port,
            PGDATABASE: "postgres",
            PGUSER: decodeURIComponent(db.username),
            PGPASSWORD: decodeURIComponent(db.password),
            PGSSLMODE: "disable",
            PGSERVICE: "",
            PGOPTIONS: "",
          },
          input: query,
          encoding: "utf8",
          timeout: 15000,
        },
      );
      assert.equal(
        result.status,
        0,
        "Local SQL fixture/check failed (diagnostics suppressed)",
      );
      return result.stdout.trim();
    };
    sql("select 1;");
    const uuid = (value: unknown): string => {
      assert.ok(
        typeof value === "string" && /^[0-9a-f-]{36}$/i.test(value),
        "Expected fixture UUID",
      );
      return value;
    };
    const request = async (
      path: string,
      method: string,
      body: unknown,
      token = service,
    ) => {
      const response = await localFetch(origin.origin + path, {
        method,
        headers: {
          apikey: anon,
          authorization: "Bearer " + token,
          "content-type": "application/json",
        },
        ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      });
      const value = response.status === 204 ? null : await response.json();
      return { ok: response.ok, status: response.status, value };
    };
    const rpc = (name: string, body: unknown, token = service) =>
      request("/rest/v1/rpc/" + name, "POST", body, token);
    const create = async (pending: boolean) => {
      const email = "phase1b-" + crypto.randomUUID() + "@example.invalid";
      const password = randomReceipt() + "a1!";
      const result = await request("/auth/v1/admin/users", "POST", {
        email,
        password,
        email_confirm: true,
        app_metadata: pending ? { cots_forced_password_setup: true } : {},
        user_metadata: { full_name: "Local Phase 1B fixture" },
      });
      assert.ok(result.ok, "Local Auth fixture creation failed");
      return { id: uuid(result.value.id), email, password };
    };
    let creator = sql(
      "select user_id from public.privileged_role_slots where role='administrator';",
    );
    if (!creator) {
      creator = (await create(false)).id;
      sql(
        `select public.appoint_initial_role('administrator','${
          uuid(creator)
        }');`,
      );
    }
    uuid(creator);
    const fixture = await create(true);
    const register = async (id: string, fence: string | null = null) => {
      const result = await rpc("register_temporary_credentials_v2", {
        person: id,
        creator,
        valid_hours: 72,
        reissue: fence,
      });
      assert.ok(result.ok, "Local issuance failed");
    };
    const login = async (email: string, password: string) =>
      request(
        "/auth/v1/token?grant_type=password",
        "POST",
        { email, password },
        anon,
      );
    const trust = (token: string) => {
      const claims = JSON.parse(
        Buffer.from(token.split(".")[1], "base64url").toString(),
      );
      const person = uuid(claims.sub),
        sid = uuid(claims.session_id),
        device = crypto.randomUUID();
      sql(
        `insert into cots_private.trusted_devices(id,user_id,device_hash) values('${device}','${person}',repeat(md5('${device}'),2));
      insert into cots_private.trusted_sessions(session_id,user_id,device_id) values('${sid}','${person}','${device}')
      on conflict(session_id) do nothing;`,
      );
    };
    await register(fixture.id);
    let current = await login(fixture.email, fixture.password);
    assert.ok(current.ok, "Temporary login failed");
    let token = current.value.access_token as string;
    trust(token);
    let status = (await rpc("account_status", {}, token)).value;
    const originalIssuance = uuid(status.issuance_id);
    await t.test("no replacement, anonymous callers and fabricated issuances cannot complete", async () => {
      assert.equal(status.completion_state, "replacement_required");
      assert.ok(!(await rpc("complete_password_change", {}, token)).ok);
      assert.ok(
        !(await rpc("complete_temporary_password_change", {
          issuance: crypto.randomUUID(),
        }, token)).ok,
      );
      assert.ok(!(await rpc("complete_password_change", {}, anon)).ok);
    });
    await t.test("native Administrator update cannot create or reuse a witness", async () => {
      const result = await request(
        "/auth/v1/admin/users/" + fixture.id,
        "PUT",
        { password: randomReceipt() + "b2!" },
      );
      assert.ok(result.ok);
      assert.equal(
        sql(
          `select count(*) from cots_private.temporary_password_witnesses where user_id='${fixture.id}';`,
        ),
        "0",
      );
      assert.equal(
        sql(
          `select (reissue_id is not null)::text from cots_private.temporary_credentials where user_id='${fixture.id}';`,
        ),
        "true",
      );
      // This deliberately demonstrates out-of-band admin safety. Quiesced,
      // LOCAL-only fixture reconciliation obtains its existing private fence;
      // production has no automatic fence-release/timeout path.
      const fence = uuid(
        sql(
          `select reissue_id from cots_private.temporary_credentials where user_id='${fixture.id}';`,
        ),
      );
      const temporary = randomReceipt() + "c3!";
      assert.ok(
        (await request("/auth/v1/admin/users/" + fixture.id, "PUT", {
          password: temporary,
        })).ok,
      );
      await register(fixture.id, fence);
      current = await login(fixture.email, temporary);
      assert.ok(current.ok);
      token = current.value.access_token;
      fixture.password = temporary;
      trust(token);
      assert.ok(
        !(await rpc("complete_temporary_password_change", {
          issuance: originalIssuance,
        }, token)).ok,
      );
    });
    const replacement = randomReceipt() + "d4!";
    await t.test("witness failure rolls back native password replacement", async () => {
      const name = "phase1b_local_failure_" +
        crypto.randomUUID().replaceAll("-", "");
      sql(
        `alter table cots_private.temporary_password_witnesses add constraint ${name} check(user_id<>'${fixture.id}'::uuid) not valid;`,
      );
      try {
        assert.ok(
          !(await request("/auth/v1/user", "PUT", {
            password: replacement,
            current_password: fixture.password,
          }, token)).ok,
        );
        assert.ok(
          (await login(fixture.email, fixture.password)).ok,
          "Failed native transaction must retain old password",
        );
        assert.ok(
          !(await login(fixture.email, replacement)).ok,
          "Rolled-back password must not authenticate",
        );
      } finally {
        sql(
          `alter table cots_private.temporary_password_witnesses drop constraint ${name};`,
        );
      }
    });
    await t.test("native user update witnesses current issuance without unlocking it", async () => {
      assert.ok(
        (await request("/auth/v1/user", "PUT", {
          password: replacement,
          current_password: fixture.password,
        }, token)).ok,
      );
      assert.equal(
        sql(
          `select count(*) from auth.audit_log_entries where payload->>'action'='user_updated_password' and payload->>'actor_id'='${fixture.id}';`,
        ),
        "1",
      );
      assert.equal(
        sql(
          `select count(*) from cots_private.temporary_password_witnesses where user_id='${fixture.id}';`,
        ),
        "1",
      );
      status = (await rpc("account_status", {}, token)).value;
      assert.equal(status.completion_state, "ready_to_complete");
      assert.equal(status.must_change_password, true);
    });
    await t.test("completion rollback, restart, concurrent retries and expiry after replacement", async () => {
      sql(
        `begin; select set_config('request.jwt.claims','${
          JSON.stringify({
            role: "authenticated",
            sub: fixture.id,
            session_id: JSON.parse(
              Buffer.from(token.split(".")[1], "base64url").toString(),
            ).session_id,
          })
        }',true);
      select public.complete_password_change(); rollback;`,
      );
      assert.equal(
        (await rpc("account_status", {}, token)).value.must_change_password,
        true,
      );
      sql(
        `update cots_private.temporary_credentials t set expires_at=w.witnessed_at+interval '1 microsecond'
      from cots_private.temporary_password_witnesses w where t.user_id='${fixture.id}' and w.issuance_id=t.issuance_id;
      select cots_private.expire_temporary_credentials();`,
      );
      // Simulate restart: discard the original session and sign in with the new
      // password. Completion is intentionally NOT tied to the original token.
      current = await login(fixture.email, replacement);
      assert.ok(current.ok);
      token = current.value.access_token;
      trust(token);
      status = (await rpc("account_status", {}, token)).value;
      assert.equal(status.completion_state, "ready_to_complete");
      const outcomes = await Promise.all(
        [1, 2].map(() =>
          rpc("complete_temporary_password_change", {
            issuance: status.issuance_id,
          }, token)
        ),
      );
      assert.ok(
        outcomes.every((r) => r.ok && r.value.completion_state === "completed"),
      );
      assert.ok((await rpc("complete_password_change", {}, token)).ok);
      assert.equal(
        sql(
          `select count(*) from public.audit_events where action='temporary_password_replaced' and actor_id='${fixture.id}';`,
        ),
        "1",
      );
    });
    await t.test("coordinated Administrator reissue invalidates a real earlier witness", async () => {
      const pending = await create(true);
      await register(pending.id);
      let signed = await login(pending.email, pending.password);
      assert.ok(signed.ok);
      let session = signed.value.access_token;
      trust(session);
      const prior =
        (await rpc("account_status", {}, session)).value.issuance_id;
      assert.ok(
        (await request("/auth/v1/user", "PUT", {
          password: randomReceipt() + "f6!",
          current_password: pending.password,
        }, session)).ok,
      );
      assert.equal(
        (await rpc("account_status", {}, session)).value.completion_state,
        "ready_to_complete",
      );
      const begun = await rpc("begin_temporary_credential_reissue", {
        person: pending.id,
        creator,
      });
      assert.ok(begun.ok);
      const fence = uuid(begun.value);
      assert.ok(
        !(await rpc(
          "complete_temporary_password_change",
          { issuance: prior },
          session,
        )).ok,
      );
      assert.ok(
        !(await rpc("begin_temporary_credential_reissue", {
          person: pending.id,
          creator,
        })).ok,
      );
      const temporary = randomReceipt() + "g7!";
      assert.ok(
        (await request("/auth/v1/admin/users/" + pending.id, "PUT", {
          password: temporary,
        })).ok,
      );
      await register(pending.id, fence);
      signed = await login(pending.email, temporary);
      assert.ok(signed.ok);
      session = signed.value.access_token;
      trust(session);
      assert.equal(
        (await rpc("account_status", {}, session)).value.completion_state,
        "replacement_required",
      );
      assert.ok(
        !(await rpc(
          "complete_temporary_password_change",
          { issuance: prior },
          session,
        )).ok,
      );
      assert.equal(
        sql(
          `select count(*) from public.audit_events where action='temporary_password_replaced' and actor_id='${pending.id}';`,
        ),
        "0",
      );
    });
    await t.test("unwitnessed expired issuance remains restricted", async () => {
      const expired = await create(true);
      await register(expired.id);
      const signed = await login(expired.email, expired.password);
      assert.ok(signed.ok);
      trust(signed.value.access_token);
      sql(
        `update cots_private.temporary_credentials set issued_at=now()-interval '3 hours',expires_at=now()-interval '1 hour' where user_id='${expired.id}';`,
      );
      assert.ok(
        !(await rpc("complete_password_change", {}, signed.value.access_token))
          .ok,
      );
      sql("select cots_private.expire_temporary_credentials();");
      assert.ok(!(await login(expired.email, expired.password)).ok);
    });
    await t.test("combined Phase 1A recovery witnesses replacement, never bypasses trusted completion", async () => {
      const combined = await create(true);
      await register(combined.id);
      const tasks: Promise<void>[] = [];
      let code = "";
      const backend = createBackend(
        {
          url: origin.origin,
          publicKey: anon,
          serviceKey: service,
          mailKey: "unused",
          sender: "unused@example.invalid",
          template: "",
        },
        (job) => tasks.push(job),
        localFetch,
      );
      backend.send = async (_email, otp) => {
        code = otp;
      };
      const handler = createRecoveryHandler(
        backend,
        await RecoveryCrypto.create(randomReceipt()),
      );
      const call = async (body: unknown) => {
        const response = await handler(
          new Request(origin.origin + "/functions/v1/password-recovery", {
            method: "POST",
            body: JSON.stringify(body),
          }),
        );
        assert.equal(response.status, 200, "Local recovery request failed");
        return await response.json();
      };
      const issued = await call({ action: "request", email: combined.email });
      await Promise.all(tasks);
      const verified = await call({
        action: "verify",
        receipt: issued.receipt,
        email: combined.email,
        code,
      });
      const password = randomReceipt() + "e5!";
      assert.equal(
        (await call({ action: "complete", proof: verified.proof, password }))
          .password_changed,
        true,
      );
      assert.equal(
        sql(
          `select must_change_password::text from public.profiles where id='${combined.id}';`,
        ),
        "true",
      );
      const signed = await login(combined.email, password);
      assert.ok(signed.ok);
      const session = signed.value.access_token;
      assert.ok(
        !(await rpc("complete_password_change", {}, session)).ok,
        "Untrusted device must stay restricted",
      );
      trust(session);
      assert.ok((await rpc("complete_password_change", {}, session)).ok);
      for (const action of ["password_reset", "temporary_password_replaced"]) {
        assert.equal(
          sql(
            `select count(*) from public.audit_events where action='${action}' and actor_id='${combined.id}';`,
          ),
          "1",
        );
      }
    });
    // Append-only history and disposable fixtures intentionally remain LOCAL.
  },
);
