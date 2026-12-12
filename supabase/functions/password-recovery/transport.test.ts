import { test } from "node:test";
import assert from "node:assert/strict";
import { createBackend } from "./transport.ts";
import { NativeFailure } from "./recovery.ts";

const config = {
  url: "https://fixture.invalid",
  serviceKey: "fixture-server-key",
  publicKey: "fixture-public-key",
  mailKey: "fixture-mail-key",
  sender: "sender@example.invalid",
  template: "COTS Monitor {{ .Token }} {{ .Email }}",
};
test("credential update uses native user endpoint with user JWT, never admin credentials", async () => {
  const calls: { url: string; init: RequestInit }[] = [];
  const fetcher = (async (url: RequestInfo | URL, init: RequestInit = {}) => {
    calls.push({ url: String(url), init });
    return Response.json({ id: "fixture-user" });
  }) as typeof fetch;
  const backend = createBackend(config, () => {}, fetcher);
  await backend.update({
    userId: "fixture-user",
    sessionId: "fixture-session",
    accessToken: "fixture-user-jwt",
    expiresAt: 123,
  }, "FixturePassword!123");
  assert.equal(calls[0].url, "https://fixture.invalid/auth/v1/user");
  assert.equal(calls[0].init.method, "PUT");
  assert.equal(calls[0].init.redirect, "error");
  const headers = new Headers(calls[0].init.headers);
  assert.equal(headers.get("authorization"), "Bearer fixture-user-jwt");
  assert.equal(headers.get("apikey"), config.publicKey);
  assert.deepEqual(JSON.parse(String(calls[0].init.body)), {
    password: "FixturePassword!123",
  });
});
test("only recovery link generation uses the backend key and never a signup operation", async () => {
  const fetcher = (async (url: RequestInfo | URL, init: RequestInit = {}) => {
    assert.equal(
      String(url),
      "https://fixture.invalid/auth/v1/admin/generate_link",
    );
    assert.deepEqual(JSON.parse(String(init.body)), {
      type: "recovery",
      email: "diver@example.invalid",
    });
    assert.equal(
      new Headers(init.headers).get("authorization"),
      "Bearer " + config.serviceKey,
    );
    return Response.json({ id: "fixture-user", email_otp: "123456" });
  }) as typeof fetch;
  const backend = createBackend(config, () => {}, fetcher);
  assert.deepEqual(await backend.generate("diver@example.invalid"), {
    userId: "fixture-user",
    code: "123456",
  });
});
test("native error codes are preserved, arbitrary upstream diagnostics are discarded", async () => {
  const backend = createBackend(
    config,
    () => {},
    (async () =>
      Response.json({
        code: "same_password",
        message: "fixture-sensitive-diagnostics",
      }, { status: 422 })) as typeof fetch,
  );
  await assert.rejects(
    backend.update({
      userId: "fixture-user",
      sessionId: "fixture-session",
      accessToken: "fixture-token",
      expiresAt: 123,
    }, "FixturePassword!123"),
    (error) =>
      error instanceof NativeFailure && error.code === "same_password" &&
      !error.message.includes("fixture-sensitive-diagnostics"),
  );
});
test("unknown 5xx and transport failures remain uncertain instead of definitive rejection", async () => {
  const backend = createBackend(
    config,
    () => {},
    (async () =>
      Response.json({ message: "fixture-sensitive" }, {
        status: 500,
      })) as typeof fetch,
  );
  await assert.rejects(
    backend.update({
      userId: "fixture-user",
      sessionId: "fixture-session",
      accessToken: "fixture-token",
      expiresAt: 123,
    }, "FixturePassword!123"),
    (error) =>
      error instanceof Error && !(error instanceof NativeFailure) &&
      !error.message.includes("fixture-sensitive"),
  );
});
test("branded email substitutes and escapes code and address without external redirects", async () => {
  const backend = createBackend(
    config,
    () => {},
    (async (url: RequestInfo | URL, init: RequestInit = {}) => {
      assert.equal(String(url), "https://api.brevo.com/v3/smtp/email");
      assert.equal(init.redirect, "error");
      const body = JSON.parse(String(init.body));
      assert.equal(body.subject, "Reset your COTS Monitor password");
      assert.equal(
        body.htmlContent,
        "COTS Monitor 123456 diver@example.invalid",
      );
      return Response.json({});
    }) as typeof fetch,
  );
  await backend.send("diver@example.invalid", "123456");
});
