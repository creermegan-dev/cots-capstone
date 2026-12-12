// Destructive synthetic fixtures: opt-in, disposable LOCAL Auth/Postgres only.
// Native Auth is exercised without sending mail outside the local mail sink.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { randomReceipt } from "../password-recovery/recovery.ts";

test("real local Auth: delayed setup marker and provisioning failure stay restricted", {
  skip: process.env.COTS_LOCAL_AUTH_INTEGRATION !== "1",
}, async (t) => {
  const origin = new URL(process.env.COTS_LOCAL_SUPABASE_URL ?? "http://127.0.0.1:54321");
  const db = new URL(process.env.COTS_LOCAL_DB_URL ?? "postgresql://postgres:postgres@127.0.0.1:54322/postgres");
  for (const target of [origin, db]) {
    assert.ok(["localhost", "127.0.0.1", "[::1]"].includes(target.hostname), "Loopback only");
    assert.ok(!target.search && !target.hash, "No connection overrides");
  }
  assert.ok(origin.protocol === "http:" && ["44321", "54321"].includes(origin.port) &&
    origin.pathname === "/" && !origin.username && !origin.password);
  assert.ok(db.protocol === "postgresql:" && ["44322", "54322"].includes(db.port) && db.pathname === "/postgres");
  const service = process.env.COTS_LOCAL_SERVICE_ROLE_KEY;
  const anon = process.env.COTS_LOCAL_ANON_KEY;
  assert.ok(service && anon, "Disposable local keys required; never print them");
  const sql = (query: string): string => {
    const result = spawnSync("psql", ["-X", "-qAt", "-v", "ON_ERROR_STOP=1"], {
      env: { ...process.env, PGHOST: db.hostname, PGPORT: db.port, PGDATABASE: "postgres",
        PGUSER: decodeURIComponent(db.username), PGPASSWORD: decodeURIComponent(db.password),
        PGSSLMODE: "disable", PGSERVICE: "", PGOPTIONS: "" },
      input: query, encoding: "utf8", timeout: 15000,
    });
    assert.equal(result.status, 0, "Local SQL fixture/check failed (sensitive diagnostics suppressed)");
    return result.stdout.trim();
  };
  const identity = JSON.parse(sql("select json_build_object('db',current_database(),'session',session_user,'role',current_user);"));
  assert.deepEqual(identity, { db: "postgres", session: "postgres", role: "postgres" });
  const uuid = (value: unknown): string => {
    assert.ok(typeof value === "string" && /^[0-9a-f-]{36}$/i.test(value), "Fixture UUID required");
    return value;
  };
  const request = async (path: string, method: string, body: unknown, token = service) => {
    const url = new URL(path, origin);
    assert.equal(url.origin, origin.origin, "External network forbidden");
    const response = await fetch(url, { method, redirect: "error",
      headers: { apikey: anon, authorization: "Bearer " + token, "content-type": "application/json" },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }) });
    // HTTP 204 is the only expected non-JSON response. State, never status alone,
    // authorizes successful completion in the assertions below.
    const value = response.status === 204 ? null : await response.json();
    return { ok: response.ok, status: response.status, value };
  };
  const rpc = (name: string, body: unknown, token = service) => request("/rest/v1/rpc/" + name, "POST", body, token);
  const create = async (marked: boolean) => {
    const email = "f1-native-" + crypto.randomUUID() + "@example.invalid";
    const password = randomReceipt() + "a1!";
    const result = await request("/auth/v1/admin/users", "POST", { email, password, email_confirm: true,
      app_metadata: marked ? { cots_forced_password_setup: true } : {},
      user_metadata: { full_name: "Synthetic local provisioning test" } });
    assert.ok(result.ok, "Native local creation failed");
    return { id: uuid(result.value.id), email, password };
  };
  let creator = sql("select user_id from public.privileged_role_slots where role='administrator';");
  if (!creator) {
    creator = (await create(false)).id;
    sql(`select public.appoint_initial_role('administrator','${uuid(creator)}');`);
  }
  uuid(creator);
  const snapshot = (id: string) => JSON.parse(sql(`select json_build_object(
    'marker',coalesce(u.raw_app_meta_data->>'cots_forced_password_setup',''),
    'stored',p.must_change_password,'pending',cots_private.has_pending_temporary_password(u.id),
    'credentials',(select count(*) from cots_private.temporary_credentials where user_id=u.id),
    'witnesses',(select count(*) from cots_private.temporary_password_witnesses where user_id=u.id),
    'completed_audits',(select count(*) from public.audit_events where actor_id=u.id and action='temporary_password_replaced'))
    from auth.users u join public.profiles p on p.id=u.id where u.id='${uuid(id)}';`));
  const login = (email: string, password: string) => request("/auth/v1/token?grant_type=password", "POST", { email, password }, anon);
  const trust = (token: string) => {
    const claims = JSON.parse(Buffer.from(token.split(".")[1], "base64url").toString());
    const person = uuid(claims.sub), sid = uuid(claims.session_id), device = crypto.randomUUID();
    sql(`insert into cots_private.trusted_devices(id,user_id,device_hash)
      values('${device}','${person}',repeat(md5('${device}'),2));
      insert into cots_private.trusted_sessions(session_id,user_id,device_id)
      values('${sid}','${person}','${device}') on conflict(session_id) do nothing;`);
  };
  const fixture = await create(true);
  let token = "";
  await t.test("actual native create commits marker and restriction before registration", () => {
    assert.deepEqual(snapshot(fixture.id), { marker: "true", stored: true, pending: true,
      credentials: 0, witnesses: 0, completed_audits: 0 });
  });
  await t.test("failed registration leaves missing-issuance account restricted and protected REST denied", async () => {
    const failed = await rpc("register_temporary_credentials_v2", { person: fixture.id, creator, valid_hours: 0 });
    assert.equal(failed.ok, false);
    assert.equal(failed.value.code, "22023");
    assert.equal(snapshot(fixture.id).pending, true);
    assert.equal(snapshot(fixture.id).credentials, 0);
    const signed = await login(fixture.email, fixture.password);
    assert.ok(signed.ok, "Native login may exist, but application access must stay restricted");
    token = signed.value.access_token;
    trust(token);
    const status = await rpc("account_status", {}, token);
    assert.ok(status.ok);
    assert.equal(status.value.must_change_password, true);
    assert.equal(status.value.completion_state, "unknown");
    const read = await request("/rest/v1/profiles?select=id", "GET", undefined, token);
    assert.equal(read.ok, false);
    assert.equal(read.value.message, "password_change_required");
    const write = await request("/rest/v1/profiles?id=eq." + fixture.id, "PATCH", { full_name: "Denied local edit" }, token);
    assert.equal(write.ok, false);
    assert.equal(write.value.message, "password_change_required");
    assert.equal((await rpc("complete_password_change", {}, token)).ok, false);
    assert.equal(snapshot(fixture.id).completed_audits, 0);
  });
  await t.test("user-editable metadata cannot clear server marker or authorize completion", async () => {
    const result = await request("/auth/v1/user", "PUT", {
      data: { cots_forced_password_setup: false, must_change_password: false },
      app_metadata: { cots_forced_password_setup: false },
    }, token);
    assert.equal(result.status, 403, "Native Auth rejects client edits to server metadata");
    assert.ok((await request("/auth/v1/user", "PUT", {
      data: { cots_forced_password_setup: false, must_change_password: false },
    }, token)).ok, "Permitted user metadata edits must still work");
    assert.equal(snapshot(fixture.id).marker, "true");
    assert.equal(snapshot(fixture.id).pending, true);
    assert.equal(snapshot(fixture.id).stored, true);
    assert.equal((await rpc("complete_password_change", {}, token)).ok, false);
  });
  await t.test("normal registration, native replacement and independent completion remain valid", async () => {
    assert.ok((await rpc("register_temporary_credentials_v2", { person: fixture.id, creator, valid_hours: 72 })).ok);
    // A fresh native login is required after the current issuance is established.
    const signed = await login(fixture.email, fixture.password);
    assert.ok(signed.ok);
    token = signed.value.access_token;
    trust(token);
    let status = (await rpc("account_status", {}, token)).value;
    assert.equal(status.completion_state, "replacement_required");
    const issuance = uuid(status.issuance_id);
    assert.ok((await request("/auth/v1/user", "PUT", {
      password: randomReceipt() + "b2!", current_password: fixture.password,
    }, token)).ok);
    status = (await rpc("account_status", {}, token)).value;
    assert.equal(status.completion_state, "ready_to_complete");
    assert.equal(status.must_change_password, true);
    assert.equal(snapshot(fixture.id).pending, true);
    const completed = await rpc("complete_temporary_password_change", { issuance }, token);
    assert.ok(completed.ok);
    assert.equal(completed.value.completion_state, "completed");
    assert.equal(completed.value.must_change_password, false);
    assert.ok((await rpc("complete_password_change", {}, token)).ok);
    assert.deepEqual(snapshot(fixture.id), { marker: "true", stored: false, pending: false,
      credentials: 1, witnesses: 1, completed_audits: 1 });
    const read = await request("/rest/v1/profiles?select=id&id=eq." + fixture.id, "GET", undefined, token);
    assert.ok(read.ok, "Positive control: genuinely completed account can access its profile");
    assert.equal(read.value.length, 1);
  });
  await t.test("unrelated and repeated native Administrator metadata updates do not relock completion", async () => {
    for (const app_metadata of [
      { cots_forced_password_setup: true, local_note: "unrelated" },
      { cots_forced_password_setup: true },
      { cots_forced_password_setup: false },
      { cots_forced_password_setup: true },
    ]) {
      assert.ok((await request("/auth/v1/admin/users/" + fixture.id, "PUT", { app_metadata })).ok);
      const state = snapshot(fixture.id);
      assert.equal(state.pending, false);
      assert.equal(state.stored, false);
      assert.equal(state.completed_audits, 1);
      assert.equal((await rpc("account_status", {}, token)).value.completion_state, "completed");
    }
  });
  await t.test("native self-registration ignores user-owned marker and preserves ordinary login", async () => {
    const email = "f1-signup-" + crypto.randomUUID() + "@example.invalid";
    const password = randomReceipt() + "c3!";
    const signup = await request("/auth/v1/signup", "POST", { email, password,
      data: { full_name: "Local ordinary signup", cots_forced_password_setup: true, must_change_password: true } }, anon);
    assert.ok(signup.ok, "Native local signup failed");
    const person = uuid(signup.value.user?.id ?? signup.value.id);
    const before = snapshot(person);
    assert.equal(before.marker, "");
    assert.equal(before.pending, false);
    assert.equal(before.stored, false);
    // Local synthetic confirmation only; no external email or delivery claim.
    assert.ok((await request("/auth/v1/admin/users/" + person, "PUT", { email_confirm: true })).ok);
    const signed = await login(email, password);
    assert.ok(signed.ok);
    trust(signed.value.access_token);
    assert.equal((await rpc("account_status", {}, signed.value.access_token)).value.completion_state, "completed");
    const forbidden = await request("/auth/v1/user", "PUT", {
      data: { cots_forced_password_setup: true, must_change_password: false },
      app_metadata: { cots_forced_password_setup: true },
    }, signed.value.access_token);
    assert.equal(forbidden.status, 403, "User cannot activate a server-owned marker");
    assert.ok((await request("/auth/v1/user", "PUT", {
      data: { cots_forced_password_setup: true, must_change_password: false },
    }, signed.value.access_token)).ok, "Ordinary user metadata remains editable");
    assert.equal(snapshot(person).marker, "");
    assert.equal(snapshot(person).pending, false);
  });
  await t.test("historical marked orphan remains unknown without automatic row repair or invented evidence", async () => {
    const historical = await create(true);
    // Deliberately model a PRE-FIX ambiguous stored row in this disposable DB.
    sql(`update public.profiles set must_change_password=false where id='${historical.id}';`);
    const state = snapshot(historical.id);
    assert.deepEqual(state, { marker: "true", stored: false, pending: true,
      credentials: 0, witnesses: 0, completed_audits: 0 });
    const signed = await login(historical.email, historical.password);
    assert.ok(signed.ok);
    trust(signed.value.access_token);
    const status = (await rpc("account_status", {}, signed.value.access_token)).value;
    assert.equal(status.must_change_password, true);
    assert.equal(status.completion_state, "unknown");
    assert.equal((await rpc("complete_password_change", {}, signed.value.access_token)).ok, false);
    assert.deepEqual(snapshot(historical.id), state, "Status checks must not repair or unlock history");
    const read = await request("/rest/v1/profiles?select=id", "GET", undefined, signed.value.access_token);
    assert.equal(read.ok, false);
    assert.equal(read.value.message, "password_change_required");
  });
  // Append-only evidence and synthetic accounts intentionally remain local.
});
