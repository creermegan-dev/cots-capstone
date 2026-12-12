// Explicit opt-in, loopback-only. Needs a disposable local stack with ALL migrations.
// No Brevo calls: the integration captures generated mail in memory.
import { test } from "node:test";
import assert from "node:assert/strict";
import { createBackend } from "./transport.ts";
import {
  createRecoveryHandler,
  randomReceipt,
  RecoveryCrypto,
} from "./recovery.ts";

const enabled = process.env.COTS_LOCAL_AUTH_INTEGRATION === "1";
test(
  "real local Auth: recovery/ordinary OTP, password change, replay and audit integrity",
  { skip: !enabled },
  async () => {
    const origin = new URL(
      process.env.COTS_LOCAL_SUPABASE_URL ?? "http://127.0.0.1:54321",
    );
    assert.ok(
      origin.protocol === "http:" &&
        ["localhost", "127.0.0.1", "[::1]"].includes(origin.hostname) &&
        ["54321", "44321"].includes(origin.port) && !origin.username &&
        !origin.password && origin.pathname === "/",
      "Only the disposable loopback Supabase API is allowed",
    );
    const publicKey = process.env.COTS_LOCAL_ANON_KEY;
    const serviceKey = process.env.COTS_LOCAL_SERVICE_ROLE_KEY;
    assert.ok(
      publicKey && serviceKey,
      "Local-only API keys must be supplied without printing them",
    );
    const url = origin.origin;
    // Guard EVERY outgoing request, including redirects; never send actual email.
    const localFetch =
      (async (input: RequestInfo | URL, init: RequestInit = {}) => {
        const target = new URL(String(input));
        assert.equal(
          target.origin,
          origin.origin,
          "External network forbidden",
        );
        return await fetch(input, { ...init, redirect: "error" });
      }) as typeof fetch;
    const admin = async (path: string, body: unknown) => {
      const response = await localFetch(url + "/auth/v1" + path, {
        method: "POST",
        headers: {
          apikey: serviceKey,
          authorization: "Bearer " + serviceKey,
          "content-type": "application/json",
        },
        body: JSON.stringify(body),
      });
      assert.ok(response.ok, "Local Auth fixture request failed");
      return await response.json();
    };
    const email = "phase1a-" + crypto.randomUUID() + "@example.invalid";
    const oldPassword = randomReceipt() + "a1!";
    const newPassword = randomReceipt() + "b2!";
    const user = await admin("/admin/users", {
      email,
      password: oldPassword,
      email_confirm: true,
    });
    assert.ok(user.id);
    let code = "";
    const tasks: Promise<void>[] = [];
    const backend = createBackend(
      {
        url,
        serviceKey,
        publicKey,
        mailKey: "unused",
        sender: "unused@example.invalid",
        template: "",
      },
      (task) => tasks.push(task),
      localFetch,
    );
    backend.send = async (_email, otp) => {
      code = otp;
    };
    const keys = await RecoveryCrypto.create(randomReceipt());
    const handler = createRecoveryHandler(backend, keys);
    const call = async (body: Record<string, unknown>) => {
      const response = await handler(
        new Request(url + "/functions/v1/password-recovery", {
          method: "POST",
          body: JSON.stringify(body),
        }),
      );
      assert.equal(
        response.status,
        200,
        "Local recovery protocol operation failed",
      );
      return await response.json();
    };
    const requested = await call({ action: "request", email });
    await Promise.all(tasks);
    assert.ok(code);
    const verified = await call({
      action: "verify",
      receipt: requested.receipt,
      email,
      code,
    });
    const opened = await keys.open(verified.proof);
    const payload = JSON.parse(
      Buffer.from(opened.session.accessToken.split(".")[1], "base64url")
        .toString(),
    );
    assert.equal(payload.sub, user.id);
    assert.ok(payload.session_id);
    // Both values are supported deliberately; receipt provenance, not AMR,
    // supplies the authorization distinction. Never print either token.
    assert.ok(
      payload.amr.some((m: { method: string }) =>
        ["otp", "recovery"].includes(m.method)
      ),
    );
    const body = {
      action: "complete",
      proof: verified.proof,
      password: newPassword,
    };
    assert.equal((await call(body)).password_changed, true);
    assert.equal((await call(body)).password_changed, true);
    const login = await localFetch(url + "/auth/v1/token?grant_type=password", {
      method: "POST",
      headers: { apikey: publicKey, "content-type": "application/json" },
      body: JSON.stringify({ email, password: newPassword }),
    });
    assert.equal(login.status, 200, "Native password really changed");
    const wrong = await localFetch(url + "/auth/v1/token?grant_type=password", {
      method: "POST",
      headers: { apikey: publicKey, "content-type": "application/json" },
      body: JSON.stringify({ email, password: oldPassword }),
    });
    assert.notEqual(wrong.status, 200, "Old password must fail");
    const magic = await admin("/admin/generate_link", {
      type: "magiclink",
      email,
    });
    const ordinary = await backend.verify(email, magic.email_otp);
    const ordinaryClaims = JSON.parse(
      Buffer.from(ordinary.accessToken.split(".")[1], "base64url").toString(),
    );
    assert.ok(
      ordinaryClaims.amr.some((m: { method: string }) => m.method === "otp"),
    );
    const forged = await handler(
      new Request(url, {
        method: "POST",
        body: JSON.stringify({
          action: "complete",
          access_token: ordinary.accessToken,
          password: randomReceipt() + "a1!",
        }),
      }),
    );
    assert.equal(forged.status, 403, "Generic OTP session is not a receipt");
    const legacy = await localFetch(url + "/rest/v1/rpc/log_password_reset", {
      method: "POST",
      headers: {
        apikey: publicKey,
        authorization: "Bearer " + ordinary.accessToken,
        "content-type": "application/json",
      },
      body: "{}",
    });
    assert.notEqual(
      legacy.status,
      200,
      "Legacy logger cannot fabricate success",
    );
    const events = await localFetch(
      url +
        "/rest/v1/audit_events?select=id&action=eq.password_reset&actor_id=eq." +
        user.id,
      {
        headers: { apikey: serviceKey, authorization: "Bearer " + serviceKey },
      },
    );
    assert.ok(events.ok);
    assert.equal(
      (await events.json()).length,
      1,
      "Replay generated exactly one success",
    );
    await backend.logout(ordinary);
    // Fixtures intentionally remain in the disposable DB: append-only audit FKs
    // prohibit deleting history. Stop/reset that LOCAL stack when finished.
  },
);
