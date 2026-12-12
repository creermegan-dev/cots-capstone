import { test } from "node:test";
import assert from "node:assert/strict";
import {
  type Backend,
  createRecoveryHandler,
  NativeFailure,
  randomReceipt,
  RecoveryCrypto,
  type Session,
} from "./recovery.ts";

type Row = Record<string, unknown>;
async function fixture(options: { unknown?: boolean; limited?: boolean } = {}) {
  const keys = await RecoveryCrypto.create(randomReceipt());
  const calls: string[] = [];
  const rows = new Map<string, Row>();
  const tasks: Promise<void>[] = [];
  let updateError: Error | undefined;
  let finalizeFails = false;
  let confirmFails = false;
  let updates = 0;
  let events = 0;
  let pause: Promise<void> | undefined;
  const session: Session = {
    userId: "fixture-user",
    sessionId: "fixture-session",
    accessToken: "fixture-native-token",
    expiresAt: Date.now() / 1000 + 3600,
  };
  const backend: Backend = {
    async rpc(action, key, payload = {}) {
      calls.push(action);
      let r = rows.get(key);
      if (action === "request") {
        if (options.limited) return { ok: false };
        rows.set(key, { state: "issuing", attempts: 0 });
        return { ok: true };
      }
      if (!r) return { ok: false };
      if (action === "subject") {
        return { ok: !options.unknown, user_id: session.userId };
      }
      if (action === "issue") {
        r.mac = payload.otp_mac;
        return { ok: true };
      }
      if (action === "sent") {
        r.state = "issued";
        return { ok: true };
      }
      if (action === "verify") {
        if (r.state !== "issued" || Number(r.attempts) >= 5) {
          return { ok: false };
        }
        r.attempts = Number(r.attempts) + 1;
        if (payload.otp_mac !== r.mac) return { ok: false };
        r.state = "verifying";
        return {
          ok: true,
          user_id: session.userId,
          verification_id: "fixture-verification",
          expires_at: new Date(Date.now() + 600000).toISOString(),
        };
      }
      if (action === "bind") {
        if (payload.user_id !== session.userId || r.state !== "verifying") {
          return { ok: false };
        }
        r.state = "verified";
        return { ok: true };
      }
      if (action === "cancel") {
        if (
          ["issuing", "issued", "verifying", "verified"].includes(
            String(r.state),
          )
        ) r.state = "cancelled";
        return { ok: true };
      }
      if (
        payload.user_id !== session.userId ||
        payload.session_id !== session.sessionId
      ) return { ok: false };
      if (action === "status") {
        return { ok: true, state: r.state, operation_id: r.op };
      }
      if (action === "claim") {
        if (r.state !== "verified") return { ok: false };
        r.state = "updating";
        r.op = "fixture-operation";
        return { ok: true, operation_id: r.op };
      }
      if (payload.operation_id !== r.op) return { ok: false };
      if (action === "failed") {
        r.state = "verified";
        return { ok: true };
      }
      if (action === "uncertain") {
        r.state = "uncertain";
        return { ok: true };
      }
      if (action === "confirm") {
        if (confirmFails) throw new Error("fixture unavailable");
        r.state = "confirmed";
        return { ok: true };
      }
      if (action === "finalize") {
        if (finalizeFails) throw new Error("fixture unavailable");
        if (r.state === "confirmed") {
          events++;
          r.state = "completed";
        }
        return { ok: true };
      }
      return { ok: false };
    },
    async generate() {
      calls.push("generate");
      return { userId: session.userId, code: "123456" };
    },
    async send() {
      calls.push("send");
    },
    async verify() {
      calls.push("nativeVerify");
      return session;
    },
    async update() {
      calls.push("nativeUpdate");
      updates++;
      if (pause) await pause;
      if (updateError) throw updateError;
    },
    async logout() {
      calls.push("logout");
    },
    background(task) {
      tasks.push(task);
    },
    clientAddress() {
      return "fixture-platform-address";
    },
  };
  const handler = createRecoveryHandler(backend, keys);
  const post = async (body: Row) => {
    const response = await handler(
      new Request("http://localhost/password-recovery", {
        method: "POST",
        body: JSON.stringify(body),
      }),
    );
    return { status: response.status, body: await response.json() as Row };
  };
  const issue = async () => {
    const r = await post({ action: "request", email: "diver@example.invalid" });
    await Promise.all(tasks);
    return r.body.receipt;
  };
  const verify = async () => {
    const receipt = await issue();
    return await post({
      action: "verify",
      receipt,
      email: "diver@example.invalid",
      code: "123 456",
    });
  };
  return {
    post,
    issue,
    verify,
    calls,
    rows,
    keys,
    session,
    handler,
    stats: () => ({ updates, events }),
    setError: (e?: Error) => {
      updateError = e;
    },
    setFinalizeFailure: (v: boolean) => {
      finalizeFails = v;
    },
    setConfirmFailure: (v: boolean) => {
      confirmFails = v;
    },
    setPause: (p: Promise<void>) => {
      pause = p;
    },
  };
}

test("receipt IDs are fresh 256-bit base64url values", () => {
  const values = new Set(Array.from({ length: 100 }, randomReceipt));
  assert.equal(values.size, 100);
  for (const value of values) assert.match(value, /^[A-Za-z0-9_-]{43}$/);
});
test("dedicated key is mandatory; domain separation and tamper protection work", async () => {
  await assert.rejects(RecoveryCrypto.create("placeholder"));
  const f = await fixture();
  assert.notEqual(
    await f.keys.mac("email", "same"),
    await f.keys.mac("otp", "same"),
  );
  const proof = await f.keys.seal("a".repeat(64), f.session);
  assert.ok(!proof.includes(f.session.accessToken));
  assert.equal((await f.keys.open(proof)).session.userId, f.session.userId);
  await assert.rejects(f.keys.open(proof.slice(0, -5) + "AAAAA"));
});
test("known, unknown, and rate-limited emails get identical public response shapes", async () => {
  for (const options of [{}, { unknown: true }, { limited: true }]) {
    const f = await fixture(options);
    const receipt = await f.issue();
    assert.match(String(receipt), /^[A-Za-z0-9_-]{43}$/);
    if (options.unknown || options.limited) {
      assert.ok(!f.calls.includes("send"));
    }
  }
});
test("ordinary OTP JWTs and invented recovery claims are not a completion capability", async () => {
  const f = await fixture();
  for (const method of ["otp", "recovery", "password"]) {
    const r = await f.post({
      action: "complete",
      amr: [{ method }],
      access_token: "fixture-token",
      password: "FixturePassword!123",
    });
    assert.equal(r.status, 403);
  }
  assert.equal(f.stats().updates, 0);
  assert.equal(f.stats().events, 0);
});
test("unverified receipts and incorrect codes cannot create a proof; attempts are bounded", async () => {
  const f = await fixture();
  const receipt = await f.issue();
  assert.equal(
    (await f.post({
      action: "complete",
      receipt,
      password: "FixturePassword!123",
    })).status,
    403,
  );
  for (let i = 0; i < 5; i++) {
    assert.equal(
      (await f.post({
        action: "verify",
        receipt,
        email: "diver@example.invalid",
        code: "654321",
      })).status,
      403,
    );
  }
  assert.equal(
    (await f.post({
      action: "verify",
      receipt,
      email: "diver@example.invalid",
      code: "123456",
    })).status,
    403,
  );
  assert.ok(!f.calls.includes("nativeVerify"));
});
test("verified recovery returns only an encrypted proof, never Auth tokens or OTP", async () => {
  const f = await fixture();
  const r = await f.verify();
  assert.equal(r.status, 200);
  const serialized = JSON.stringify(r.body);
  for (
    const v of [
      "123456",
      f.session.accessToken,
      "refresh_token",
      "access_token",
    ]
  ) assert.ok(!serialized.includes(v));
  assert.equal(f.stats().events, 0); // Verification alone is not a password reset.
});
test("only native Auth success is confirmed and audited; replay changes nothing", async () => {
  const f = await fixture();
  const proof = (await f.verify()).body.proof;
  const body = { action: "complete", proof, password: "FixturePassword!123" };
  assert.equal((await f.post(body)).body.password_changed, true);
  assert.equal((await f.post(body)).body.password_changed, true);
  assert.deepEqual(f.stats(), { updates: 1, events: 1 });
  assert.ok(f.calls.indexOf("nativeUpdate") < f.calls.indexOf("confirm"));
});
test("concurrent completion never submits a second native password update", async () => {
  const f = await fixture();
  const proof = (await f.verify()).body.proof;
  let release!: () => void;
  f.setPause(
    new Promise<void>((resolve) => {
      release = resolve;
    }),
  );
  const first = f.post({
    action: "complete",
    proof,
    password: "FixturePassword!123",
  });
  while (f.stats().updates === 0) {
    await new Promise((resolve) => setTimeout(resolve, 1));
  }
  const second = await f.post({
    action: "complete",
    proof,
    password: "DifferentFixture!123",
  });
  assert.notEqual(second.status, 200);
  release();
  await first;
  assert.deepEqual(f.stats(), { updates: 1, events: 1 });
});
test("native weak-password, same-password, MFA and reauthentication failures are not bypassed", async () => {
  for (
    const code of [
      "weak_password",
      "same_password",
      "insufficient_aal",
      "reauthentication_needed",
      "current_password_required",
    ]
  ) {
    const f = await fixture();
    const proof = (await f.verify()).body.proof;
    f.setError(new NativeFailure(code));
    const r = await f.post({
      action: "complete",
      proof,
      password: "FixturePassword!123",
    });
    assert.equal(r.status, 422);
    assert.equal(r.body.code, code);
    assert.equal(f.stats().events, 0);
    assert.ok(!f.calls.includes("confirm"));
    f.setError();
    assert.equal(
      (await f.post({
        action: "complete",
        proof,
        password: "FixturePassword!123",
      })).body.password_changed,
      true,
    );
  }
});
test("unrelated password changes cannot turn an Auth failure into recovery success", async () => {
  const f = await fixture();
  const proof = (await f.verify()).body.proof;
  f.setError(new NativeFailure("same_password"));
  await f.post({ action: "complete", proof, password: "FixturePassword!123" });
  assert.equal(f.stats().events, 0);
  assert.ok(!f.calls.includes("confirm"));
});
test("timeouts and crashes stay uncertain; neither retries nor status repeat the PUT", async () => {
  const f = await fixture();
  const proof = (await f.verify()).body.proof;
  f.setError(new Error("fixture transport lost"));
  const body = { action: "complete", proof, password: "FixturePassword!123" };
  assert.equal((await f.post(body)).body.code, "recovery_uncertain");
  f.setError();
  assert.equal((await f.post(body)).body.code, "recovery_uncertain");
  assert.equal((await f.post({ action: "status", proof })).body.pending, true);
  assert.deepEqual(f.stats(), { updates: 1, events: 0 });
});
test("acknowledged update with failed finalization returns success and can drain later", async () => {
  const f = await fixture();
  const proof = (await f.verify()).body.proof;
  f.setFinalizeFailure(true);
  const r = await f.post({
    action: "complete",
    proof,
    password: "FixturePassword!123",
  });
  assert.deepEqual(r.body, { password_changed: true, audit_pending: true });
  f.setFinalizeFailure(false);
  assert.deepEqual((await f.post({ action: "status", proof })).body, {
    password_changed: true,
    audit_pending: false,
  });
  assert.deepEqual(f.stats(), { updates: 1, events: 1 });
});
test("lost confirmation never fabricates an audit record or repeats the change", async () => {
  const f = await fixture();
  const proof = (await f.verify()).body.proof;
  f.setConfirmFailure(true);
  const r = await f.post({
    action: "complete",
    proof,
    password: "FixturePassword!123",
  });
  assert.deepEqual(r.body, { password_changed: true, audit_pending: true });
  assert.equal((await f.post({ action: "status", proof })).body.pending, true);
  assert.deepEqual(f.stats(), { updates: 1, events: 0 });
});
test("cross-user/session capabilities cannot bind or complete another receipt", async () => {
  const f = await fixture();
  const proof = (await f.verify()).body.proof;
  const opened = await f.keys.open(String(proof));
  const wrong = await f.keys.seal(opened.key, {
    ...f.session,
    userId: "other-user",
  });
  assert.equal(
    (await f.post({
      action: "complete",
      proof: wrong,
      password: "FixturePassword!123",
    })).status,
    403,
  );
  assert.equal(f.stats().updates, 0);
});
test("expired and cancelled proofs are rejected", async () => {
  const f = await fixture();
  const proof = (await f.verify()).body.proof;
  const opened = await f.keys.open(String(proof));
  const expired = await f.keys.seal(opened.key, {
    ...f.session,
    expiresAt: Date.now() / 1000 - 1,
  });
  assert.equal(
    (await f.post({
      action: "complete",
      proof: expired,
      password: "FixturePassword!123",
    })).status,
    403,
  );
  await f.post({ action: "cancel", proof });
  assert.equal(
    (await f.post({
      action: "complete",
      proof,
      password: "FixturePassword!123",
    })).status,
    409,
  );
  assert.equal(f.stats().events, 0);
});
test("raw upstream errors, secrets and credential values never enter error responses", async () => {
  const f = await fixture();
  const proof = (await f.verify()).body.proof;
  const sensitive = "fixture-never-serialize-this";
  f.setError(new Error(sensitive));
  const r = await f.post({
    action: "complete",
    proof,
    password: "FixturePassword!123",
  });
  assert.ok(!JSON.stringify(r.body).includes(sensitive));
});
test("oversized requests, invalid JSON and unsupported methods fail closed", async () => {
  const f = await fixture();
  assert.equal(
    (await f.handler(new Request("http://localhost", { method: "GET" })))
      .status,
    405,
  );
  assert.equal(
    (await f.handler(
      new Request("http://localhost", { method: "POST", body: "invalid" }),
    )).status,
    403,
  );
  assert.equal(
    (await f.post({ action: "request", email: "x".repeat(17000) })).status,
    413,
  );
  assert.equal(f.stats().updates, 0);
});
