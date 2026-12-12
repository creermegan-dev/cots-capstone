import { type Backend, NativeFailure, type Session } from "./recovery.ts";

export interface TransportConfig {
  url: string;
  serviceKey: string;
  publicKey: string;
  mailKey: string;
  sender: string;
  template: string;
}
// No logging: upstream bodies may contain private credentials or personal data.
export function createBackend(
  config: TransportConfig,
  background: Backend["background"],
  fetcher: typeof fetch = fetch,
): Backend {
  const url = config.url.replace(/\/$/, "");
  const request = async (
    path: string,
    body: unknown,
    token: string,
    key = config.publicKey,
    method = "POST",
  ) => {
    const response = await fetcher(url + path, {
      method,
      redirect: "error",
      headers: {
        apikey: key,
        Authorization: "Bearer " + token,
        "content-type": "application/json",
      },
      ...(method === "GET" ? {} : { body: JSON.stringify(body) }),
      signal: AbortSignal.timeout(15000),
    });
    if (!response.ok) {
      let code = "";
      try {
        const data = await response.json();
        code = String(data.code ?? data.error_code ?? "");
      } catch { /* no diagnostics */ }
      if (response.status >= 400 && response.status < 500) {
        throw new NativeFailure(code);
      }
      throw new Error("Authentication outcome unavailable");
    }
    if (response.status === 204) return {};
    return await response.json();
  };
  const escape = (value: string) =>
    value.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(
      ">",
      "&gt;",
    ).replaceAll('"', "&quot;").replaceAll("'", "&#39;");
  return {
    async rpc(action, key, payload = {}) {
      return await request(
        "/rest/v1/rpc/recovery_receipt",
        { action, receipt_key: key, payload },
        config.serviceKey,
        config.serviceKey,
      );
    },
    async generate(email) {
      const data = await request(
        "/auth/v1/admin/generate_link",
        { type: "recovery", email },
        config.serviceKey,
        config.serviceKey,
      );
      return { userId: data.id, code: data.email_otp };
    },
    async send(email, code) {
      const html = config.template.replaceAll("{{ .Token }}", escape(code))
        .replaceAll("{{ .Email }}", escape(email));
      const response = await fetcher("https://api.brevo.com/v3/smtp/email", {
        method: "POST",
        redirect: "error",
        headers: {
          "api-key": config.mailKey,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          sender: { email: config.sender, name: "COTS Monitor" },
          to: [{ email }],
          subject: "Reset your COTS Monitor password",
          htmlContent: html,
          textContent: "Your COTS Monitor recovery code: " + code +
            ". Enter it in Forgot Password. Never share this code.",
        }),
        signal: AbortSignal.timeout(15000),
      });
      if (!response.ok) throw new Error("Recovery delivery unavailable");
    },
    async verify(email, code) {
      const data = await request("/auth/v1/verify", {
        type: "recovery",
        email,
        token: code,
      }, config.publicKey);
      // Decode only a token obtained directly from Auth over TLS, not a caller's token.
      const claims = JSON.parse(
        new TextDecoder().decode(
          Uint8Array.from(
            atob(
              data.access_token.split(".")[1].replaceAll("-", "+").replaceAll(
                "_",
                "/",
              ),
            ),
            (c) => c.charCodeAt(0),
          ),
        ),
      );
      if (
        !data.user?.id || claims.sub !== data.user.id ||
        claims.role !== "authenticated" || !claims.session_id || !claims.exp
      ) throw new Error("Recovery session unavailable");
      return {
        userId: data.user.id,
        sessionId: claims.session_id,
        accessToken: data.access_token,
        expiresAt: claims.exp,
      };
    },
    async update(session: Session, password: string) {
      // User endpoint, never admin.updateUserById. Native Auth retains its own
      // password strength, same-password, MFA, reauthentication and session rules.
      const data = await request(
        "/auth/v1/user",
        { password },
        session.accessToken,
        config.publicKey,
        "PUT",
      );
      if (data.id !== session.userId) {
        throw new Error("Authentication outcome unavailable");
      }
    },
    async logout(session) {
      await request("/auth/v1/logout?scope=local", {}, session.accessToken);
    },
    background,
    clientAddress(req) {
      // This is a gateway hint, not an authorization fact. Per-email and global
      // durable limits still apply if a platform fails to overwrite this header.
      return req.headers.get("x-real-ip") ?? "unavailable";
    },
  };
}
