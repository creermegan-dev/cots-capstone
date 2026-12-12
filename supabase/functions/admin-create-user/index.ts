// admin-create-user: Administrator-created accounts (capstone checklist I.2).
//
// POST { action: "create", email, full_name, phone?, job_title?, organization? }
// POST { action: "resend", user_id }
//
// The caller must be the signed-in Administrator on a trusted device (checked
// through public.is_administrator() with the caller's own token). The service
// role then creates the Auth user with a generated temporary password, records
// it with public.register_temporary_credentials() (forces a password change on
// first sign-in, expires the password, writes the Activity Logs) and emails the
// branded credentials through Brevo.
//
// Secrets (supabase secrets set ...): BREVO_API_KEY, BREVO_SENDER_EMAIL.
// Optional: BREVO_SENDER_NAME, COTS_LOGO_URL, COTS_APP_URL,
//           TEMPORARY_PASSWORD_HOURS (default 72).
import { reissueCredentials } from "./issuance.ts";

import { createClient } from "npm:@supabase/supabase-js@2";

import {
  buildCredentialsEmail,
  generateTemporaryPassword,
  validateNewAccount,
} from "../_shared/temporary_credentials.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function reply(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function env(name: string, fallback = ""): string {
  return Deno.env.get(name)?.trim() || fallback;
}

const SUPABASE_URL = env("SUPABASE_URL");
const ANON_KEY = env("SUPABASE_ANON_KEY");
const SERVICE_KEY = env("SUPABASE_SERVICE_ROLE_KEY");
const LOGO_URL = env(
  "COTS_LOGO_URL",
  "https://raw.githubusercontent.com/creermegan-dev/cots-capstone/main/assets/images/cots_logo.png",
);
const APP_URL = env(
  "COTS_APP_URL",
  "https://github.com/creermegan-dev/cots-capstone/releases/latest",
);
const VALID_HOURS = Math.min(
  168,
  Math.max(1, Number.parseInt(env("TEMPORARY_PASSWORD_HOURS", "72"), 10) || 72),
);

async function sendWithBrevo(
  to: { email: string; name: string },
  content: { subject: string; html: string; text: string },
): Promise<void> {
  const apiKey = env("BREVO_API_KEY");
  const sender = env("BREVO_SENDER_EMAIL");
  if (!apiKey || !sender) {
    throw new Error(
      "Email sending is not configured (BREVO_API_KEY / BREVO_SENDER_EMAIL).",
    );
  }
  const response = await fetch("https://api.brevo.com/v3/smtp/email", {
    method: "POST",
    headers: {
      "api-key": apiKey,
      "content-type": "application/json",
      accept: "application/json",
    },
    body: JSON.stringify({
      sender: { email: sender, name: env("BREVO_SENDER_NAME", "COTS Monitor") },
      to: [to],
      subject: content.subject,
      htmlContent: content.html,
      textContent: content.text,
      tags: ["cots-temporary-credentials"],
    }),
    signal: AbortSignal.timeout(15_000),
  });
  if (!response.ok) {
    throw new Error("Credential email could not be sent.");
  }
}

Deno.serve(async (req) => {
  try {
    if (req.method === "OPTIONS") {
      return new Response("ok", { headers: corsHeaders });
    }
    if (req.method !== "POST") return reply(405, { error: "Use POST." });

    const authorization = req.headers.get("Authorization") ?? "";
    if (!authorization.startsWith("Bearer ")) {
      return reply(401, { error: "Sign in as the Administrator first." });
    }

    // 1. The caller must be the trusted, active Administrator.
    const caller = createClient(SUPABASE_URL, ANON_KEY, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: userData, error: userError } = await caller.auth.getUser(
      authorization.slice("Bearer ".length),
    );
    if (userError || !userData.user) {
      return reply(401, { error: "Your session has expired. Sign in again." });
    }
    const { data: isAdmin, error: adminError } = await caller.rpc(
      "is_administrator",
    );
    if (adminError || isAdmin !== true) {
      return reply(403, {
        error:
          "Only the Administrator on a verified device can create accounts.",
      });
    }
    const creatorId = userData.user.id;

    const admin = createClient(SUPABASE_URL, SERVICE_KEY, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    let body: Record<string, unknown>;
    try {
      body = await req.json();
    } catch {
      return reply(400, { error: "Invalid request." });
    }
    const action = body.action === "resend" ? "resend" : "create";
    const temporaryPassword = generateTemporaryPassword();

    let userId: string;
    let email: string;
    let fullName: string;
    let expiresAt: string;

    if (action === "create") {
      const input = validateNewAccount(body);
      if (!input.ok) return reply(400, { error: input.error });
      const v = input.value;
      const { data, error } = await admin.auth.admin.createUser({
        email: v.email,
        password: temporaryPassword,
        // The Administrator vouches for the address; the emailed credentials
        // still have to be received there to sign in.
        email_confirm: true,
        app_metadata: { cots_forced_password_setup: true },
        user_metadata: {
          full_name: v.fullName,
          phone: v.phone,
          job_title: v.jobTitle,
          organization: v.organization,
        },
      });
      if (error || !data.user) {
        const exists = /already|registered|exists/i.test(error?.message ?? "");
        return reply(exists ? 409 : 400, {
          error: exists
            ? "An account with this email already exists."
            : "The account could not be created.",
        });
      }
      userId = data.user.id;
      email = v.email;
      fullName = v.fullName;
      const registered = await admin.rpc("register_temporary_credentials_v2", {
        person: userId,
        creator: creatorId,
        valid_hours: VALID_HOURS,
        reissue: null,
      });
      if (registered.error || typeof registered.data !== "string") {
        return reply(500, {
          error:
            "Account setup could not be confirmed. Account remains restricted.",
          user_id: userId,
        });
      }
      expiresAt = registered.data;
    } else {
      userId = typeof body.user_id === "string" ? body.user_id : "";
      const { data: profile } = await admin
        .from("profiles")
        .select("id, full_name, must_change_password")
        .eq("id", userId)
        .maybeSingle();
      if (!profile) return reply(404, { error: "Account not found." });
      if (profile.must_change_password !== true) {
        return reply(409, {
          error:
            "This person has already set their own password. They can use Forgot Password instead.",
        });
      }
      email = "";
      fullName = profile.full_name || "COTS Monitor user";
      try {
        expiresAt = await reissueCredentials({
          begin: async () => {
            const result = await admin.rpc(
              "begin_temporary_credential_reissue",
              { person: userId, creator: creatorId },
            );
            if (result.error || typeof result.data !== "string") {
              throw new Error("Reissue unavailable");
            }
            return result.data;
          },
          replace: async () => {
            const result = await admin.auth.admin.updateUserById(userId, {
              password: temporaryPassword,
            });
            if (result.error || !result.data.user?.email) {
              throw new Error("Replacement unconfirmed");
            }
            email = result.data.user.email;
          },
          register: async (fence) => {
            const result = await admin.rpc(
              "register_temporary_credentials_v2",
              {
                person: userId,
                creator: creatorId,
                valid_hours: VALID_HOURS,
                reissue: fence,
              },
            );
            if (result.error || typeof result.data !== "string") {
              throw new Error("Registration unconfirmed");
            }
            return result.data;
          },
        });
      } catch {
        return reply(409, {
          error:
            "Credential reissue could not be confirmed. Account remains restricted; Administrator reconciliation may be required.",
          user_id: userId,
        });
      }
    }

    // 3. Email the branded credentials.
    const content = buildCredentialsEmail({
      fullName,
      email,
      temporaryPassword,
      expiresAt: new Date(String(expiresAt)),
      logoUrl: LOGO_URL,
      appUrl: APP_URL,
      isResend: action === "resend",
    });
    try {
      await sendWithBrevo({ email, name: fullName }, content);
    } catch {
      return reply(502, {
        error:
          "The account is ready, but the email could not be sent. Use Resend credentials to try again.",
        user_id: userId,
        email_sent: false,
      });
    }

    return reply(200, {
      user_id: userId,
      email,
      expires_at: expiresAt,
      email_sent: true,
      action,
    });
  } catch {
    // Do not let the runtime log upstream diagnostics or request credentials.
    return reply(500, {
      error:
        "Account operation could not be confirmed. Retry account status before reissuing credentials.",
    });
  }
});
