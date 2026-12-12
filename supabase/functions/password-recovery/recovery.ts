// No platform dependencies: exercised by Node's built-in TypeScript test runner.
type Row = Record<string, unknown>;
export interface Session {
  userId: string;
  sessionId: string;
  accessToken: string;
  expiresAt: number;
}
export interface Backend {
  rpc(action: string, key: string, payload?: Row): Promise<Row>;
  generate(email: string): Promise<{ userId: string; code: string }>;
  send(email: string, code: string): Promise<void>;
  verify(email: string, code: string): Promise<Session>;
  update(session: Session, password: string): Promise<void>;
  logout(session: Session): Promise<void>;
  background(task: Promise<void>): void;
  // Only the platform's connection metadata; never accept an IP from JSON.
  clientAddress(request: Request): string;
}
export class NativeFailure extends Error {
  code: string;
  constructor(code: string) {
    super("Native authentication rejected the request");
    this.code = code;
  }
}
export class ProtocolFailure extends Error {}
const encoder = new TextEncoder();
function base64(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll(
    "/",
    "_",
  ).replaceAll("=", "");
}
function unbase64(text: string): Uint8Array<ArrayBuffer> {
  if (!/^[A-Za-z0-9_-]+$/.test(text)) throw new ProtocolFailure();
  return Uint8Array.from(
    atob(
      text.replaceAll("-", "+").replaceAll("_", "/") +
        "=".repeat((4 - text.length % 4) % 4),
    ),
    (c) => c.charCodeAt(0),
  );
}
export function randomReceipt(): string {
  return base64(crypto.getRandomValues(new Uint8Array(32)));
}

export class RecoveryCrypto {
  private macKey: CryptoKey;
  private encryptionKey: CryptoKey;
  private constructor(macKey: CryptoKey, encryptionKey: CryptoKey) {
    this.macKey = macKey;
    this.encryptionKey = encryptionKey;
  }
  static async create(secret: string): Promise<RecoveryCrypto> {
    const raw = unbase64(secret);
    if (raw.length !== 32) throw new ProtocolFailure();
    const material = await crypto.subtle.importKey("raw", raw, "HKDF", false, [
      "deriveKey",
    ]);
    const params = (info: string) => ({
      name: "HKDF",
      hash: "SHA-256",
      salt: encoder.encode("COTS Monitor recovery v1"),
      info: encoder.encode(info),
    });
    const mac = await crypto.subtle.deriveKey(
      params("fingerprints"),
      material,
      { name: "HMAC", hash: "SHA-256", length: 256 },
      false,
      ["sign"],
    );
    const aes = await crypto.subtle.deriveKey(
      params("temporary-session"),
      material,
      { name: "AES-GCM", length: 256 },
      false,
      ["encrypt", "decrypt"],
    );
    return new RecoveryCrypto(mac, aes);
  }
  async mac(domain: string, value: string): Promise<string> {
    const result = await crypto.subtle.sign(
      "HMAC",
      this.macKey,
      encoder.encode(domain + "\0" + value),
    );
    return Array.from(
      new Uint8Array(result),
      (b) => b.toString(16).padStart(2, "0"),
    ).join("");
  }
  async seal(key: string, session: Session): Promise<string> {
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const ciphertext = await crypto.subtle.encrypt(
      { name: "AES-GCM", iv, additionalData: encoder.encode("recovery-v1") },
      this.encryptionKey,
      encoder.encode(JSON.stringify({ key, session })),
    );
    return base64(iv) + "." + base64(new Uint8Array(ciphertext));
  }
  async open(proof: string): Promise<{ key: string; session: Session }> {
    try {
      const parts = proof.split(".");
      if (parts.length !== 2 || proof.length > 16384) {
        throw new ProtocolFailure();
      }
      const bytes = await crypto.subtle.decrypt(
        {
          name: "AES-GCM",
          iv: unbase64(parts[0]),
          additionalData: encoder.encode("recovery-v1"),
        },
        this.encryptionKey,
        unbase64(parts[1]),
      );
      const result = JSON.parse(new TextDecoder().decode(bytes));
      if (
        !/^[0-9a-f]{64}$/.test(result.key) || !result.session?.userId ||
        !result.session.sessionId ||
        !result.session.accessToken ||
        !Number.isFinite(result.session.expiresAt) ||
        result.session.expiresAt <= Date.now() / 1000
      ) throw new ProtocolFailure();
      return result;
    } catch {
      throw new ProtocolFailure();
    }
  }
}

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
  "Content-Type": "application/json",
};
function reply(status: number, body: Row): Response {
  return new Response(JSON.stringify(body), { status, headers: cors });
}
const safeCodes = new Set([
  "weak_password",
  "same_password",
  "reauthentication_needed",
  "current_password_required",
  "insufficient_aal",
  "session_not_found",
  "session_expired",
  "user_banned",
]);

export function createRecoveryHandler(backend: Backend, keys: RecoveryCrypto) {
  const checked = async (action: string, key: string, payload: Row = {}) => {
    const result = await backend.rpc(action, key, payload);
    if (result.ok !== true) throw new ProtocolFailure();
    return result;
  };
  const finish = async (key: string, payload: Row) => {
    // A durable confirmed state is safe to retry. Never repeat the Auth PUT.
    for (let i = 0; i < 3; i++) {
      try {
        await checked("finalize", key, payload);
        return true;
      } catch { /* No sensitive diagnostics. */ }
    }
    return false;
  };
  return async (request: Request): Promise<Response> => {
    if (request.method === "OPTIONS") {
      return new Response("ok", { headers: cors });
    }
    if (request.method !== "POST") {
      return reply(405, { code: "method_not_allowed" });
    }
    try {
      if (Number(request.headers.get("content-length") ?? 0) > 16384) {
        return reply(413, { code: "invalid_request" });
      }
      // Bound even chunked bodies; don't materialize arbitrarily large JSON.
      const reader = request.body?.getReader();
      if (!reader) throw new ProtocolFailure();
      let raw = "";
      const decoder = new TextDecoder();
      let size = 0;
      while (true) {
        const item = await reader.read();
        if (item.done) break;
        size += item.value.byteLength;
        if (size > 16384) {
          await reader.cancel();
          return reply(413, { code: "invalid_request" });
        }
        raw += decoder.decode(item.value, { stream: true });
      }
      const body = JSON.parse(raw) as Row;
      if (body.action === "request") {
        const email = typeof body.email === "string"
          ? body.email.trim().toLowerCase()
          : "";
        if (email.length > 254 || !/^\S+@\S+\.\S+$/.test(email)) {
          return reply(400, { code: "invalid_request" });
        }
        const receipt = randomReceipt();
        const key = await keys.mac("receipt", receipt);
        const expiresAt = new Date(Date.now() + 600000).toISOString();
        const gate = await backend.rpc("request", key, {
          email_key: await keys.mac("email", email),
          ip_key: await keys.mac("ip", backend.clientAddress(request)),
        });
        // Identical public response, including for unknown, disabled or limited accounts.
        // Work is backgrounded so account lookup/email latency does not become an oracle.
        if (gate.ok === true) {
          backend.background((async () => {
            try {
              const subject = await checked("subject", key, { email });
              const generated = await backend.generate(email);
              if (
                generated.userId !== subject.user_id ||
                !/^\d{6,10}$/.test(generated.code)
              ) throw new ProtocolFailure();
              await checked("issue", key, {
                user_id: generated.userId,
                otp_mac: await keys.mac("otp", key + "\0" + generated.code),
              });
              await backend.send(email, generated.code);
              await checked("sent", key);
            } catch {
              try {
                await backend.rpc("cancel", key);
              } catch { /* Unusable receipts fail closed. */ }
            }
          })());
        }
        return reply(200, { receipt, expires_at: expiresAt });
      }
      if (body.action === "verify") {
        const receipt = typeof body.receipt === "string" ? body.receipt : "";
        const email = typeof body.email === "string"
          ? body.email.trim().toLowerCase()
          : "";
        const code = typeof body.code === "string"
          ? body.code.replaceAll(" ", "")
          : "";
        if (!/^[A-Za-z0-9_-]{43}$/.test(receipt) || !/^\d{6,10}$/.test(code)) {
          throw new ProtocolFailure();
        }
        const key = await keys.mac("receipt", receipt);
        const claim = await checked("verify", key, {
          otp_mac: await keys.mac("otp", key + "\0" + code),
        });
        let session: Session | undefined;
        try {
          session = await backend.verify(email, code);
          if (
            session.userId !== claim.user_id ||
            session.expiresAt <= Date.now() / 1000
          ) throw new ProtocolFailure();
          await checked("bind", key, {
            verification_id: claim.verification_id,
            user_id: session.userId,
            session_id: session.sessionId,
          });
          // Refresh tokens are discarded. Raw access tokens never reach Flutter.
          return reply(200, {
            proof: await keys.seal(key, session),
            expires_at: new Date(Math.min(
              session.expiresAt * 1000,
              Date.parse(String(claim.expires_at)),
            )).toISOString(),
          });
        } catch {
          try {
            await backend.rpc("cancel", key);
          } catch { /* fail closed */ }
          if (session) {
            try {
              await backend.logout(session);
            } catch { /* short lived, never persisted */ }
          }
          throw new ProtocolFailure();
        }
      }
      if (
        !["complete", "status", "cancel"].includes(String(body.action)) ||
        typeof body.proof !== "string"
      ) throw new ProtocolFailure();
      const { key, session } = await keys.open(body.proof);
      const payload: Row = {
        user_id: session.userId,
        session_id: session.sessionId,
      };
      if (body.action === "cancel") {
        // Proof ownership is checked above, then cancel only non-updating work.
        await backend.rpc("cancel", key);
        try {
          await backend.logout(session);
        } catch { /* No raw errors. */ }
        return reply(200, { cancelled: true });
      }
      const state = await checked("status", key, payload);
      payload.operation_id = state.operation_id;
      if (state.state === "completed") {
        return reply(200, { password_changed: true, audit_pending: false });
      }
      if (state.state === "confirmed") {
        const finalized = await finish(key, payload);
        try {
          await backend.logout(session);
        } catch { /* Don't misreport the confirmed update. */ }
        return reply(200, {
          password_changed: true,
          audit_pending: !finalized,
        });
      }
      if (body.action === "status") {
        return reply(200, {
          password_changed: false,
          pending: ["updating", "uncertain"].includes(String(state.state)),
        });
      }
      if (state.state !== "verified") {
        return reply(409, { code: "recovery_uncertain" });
      }
      if (
        typeof body.password !== "string" || body.password.length < 12 ||
        body.password.length > 4096
      ) return reply(422, { code: "weak_password" });
      const claim = await checked("claim", key, {
        user_id: session.userId,
        session_id: session.sessionId,
      });
      payload.operation_id = claim.operation_id;
      try {
        await backend.update(session, body.password);
      } catch (error) {
        if (error instanceof NativeFailure && safeCodes.has(error.code)) {
          await backend.rpc("failed", key, payload);
          return reply(422, { code: error.code });
        }
        try {
          await backend.rpc("uncertain", key, payload);
        } catch { /* Updating also blocks another PUT. */ }
        return reply(409, { code: "recovery_uncertain" });
      }
      // From here the password has certainly changed. Do not report a failed reset.
      let confirmed = false;
      for (let i = 0; i < 3; i++) {
        try {
          await checked("confirm", key, payload);
          confirmed = true;
          break;
        } catch { /* retry same operation */ }
      }
      const finalized = confirmed && await finish(key, payload);
      try {
        await backend.logout(session);
      } catch { /* Best effort cleanup. */ }
      return reply(200, { password_changed: true, audit_pending: !finalized });
    } catch {
      // Never serialize exceptions: upstream errors may contain credentials or PII.
      return reply(403, { code: "recovery_unavailable" });
    }
  };
}
