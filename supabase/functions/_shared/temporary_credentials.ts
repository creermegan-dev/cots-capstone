// Pure helpers for the admin-create-user Edge Function: no Deno or Supabase
// APIs here, so they can be unit tested anywhere.

const UPPER = "ABCDEFGHJKLMNPQRSTUVWXYZ"; // no I, O
const LOWER = "abcdefghijkmnpqrstuvwxyz"; // no l
const DIGITS = "23456789"; // no 0, 1
const SYMBOLS = "!@#$%*-_=+?";
const ALL = UPPER + LOWER + DIGITS + SYMBOLS;

/** Unbiased random index in [0, max) using the Web Crypto API. */
function randomIndex(max: number): number {
  const limit = Math.floor(0x1_0000_0000 / max) * max;
  const buf = new Uint32Array(1);
  while (true) {
    crypto.getRandomValues(buf);
    if (buf[0] < limit) return buf[0] % max;
  }
}

/**
 * A secure temporary password: at least one upper-case letter, lower-case
 * letter, digit, and symbol; look-alike characters (0/O, 1/l/I) are left out
 * so it can be typed from an email.
 */
export function generateTemporaryPassword(length = 14): string {
  if (length < 12) throw new Error("Temporary passwords need at least 12 characters.");
  const chars = [
    UPPER[randomIndex(UPPER.length)],
    LOWER[randomIndex(LOWER.length)],
    DIGITS[randomIndex(DIGITS.length)],
    SYMBOLS[randomIndex(SYMBOLS.length)],
  ];
  while (chars.length < length) chars.push(ALL[randomIndex(ALL.length)]);
  for (let i = chars.length - 1; i > 0; i--) {
    const j = randomIndex(i + 1);
    [chars[i], chars[j]] = [chars[j], chars[i]];
  }
  return chars.join("");
}

export interface NewAccountInput {
  email: string;
  fullName: string;
  phone: string;
  jobTitle: string;
  organization: string;
}

export type ValidationResult =
  | { ok: true; value: NewAccountInput }
  | { ok: false; error: string };

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

function text(value: unknown, max: number): string {
  return typeof value === "string" ? value.trim().slice(0, max) : "";
}

/** Validates the request body sent by the Administrator's app. */
export function validateNewAccount(body: unknown): ValidationResult {
  const b = (body && typeof body === "object" ? body : {}) as Record<string, unknown>;
  const email = text(b.email, 254).toLowerCase();
  const fullName = text(b.full_name, 200);
  if (!EMAIL.test(email)) return { ok: false, error: "Enter a valid email address." };
  if (fullName.length < 2) return { ok: false, error: "Enter the person's full name." };
  return {
    ok: true,
    value: {
      email,
      fullName,
      phone: text(b.phone, 40),
      jobTitle: text(b.job_title, 120),
      organization: text(b.organization, 200),
    },
  };
}

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

export interface CredentialsEmailInput {
  fullName: string;
  email: string;
  temporaryPassword: string;
  expiresAt: Date;
  logoUrl: string;
  appUrl: string;
  isResend?: boolean;
}

export interface EmailContent {
  subject: string;
  html: string;
  text: string;
}

/** Formats a date in Philippine time, e.g. "Nov 29, 2026, 3:15 PM (PHT)". */
export function formatExpiry(date: Date): string {
  const formatted = new Intl.DateTimeFormat("en-US", {
    timeZone: "Asia/Manila",
    month: "short",
    day: "numeric",
    year: "numeric",
    hour: "numeric",
    minute: "2-digit",
  }).format(date);
  return `${formatted} (PHT)`;
}

const TEAL = "#1F7A7A";
const DARK_TEAL = "#174F57";
const TEXT = "#172B3A";
const MUTED = "#647580";

/** Branded, responsive COTS Monitor email with the temporary credentials. */
export function buildCredentialsEmail(input: CredentialsEmailInput): EmailContent {
  const name = escapeHtml(input.fullName);
  const email = escapeHtml(input.email);
  const password = escapeHtml(input.temporaryPassword);
  const expires = escapeHtml(formatExpiry(input.expiresAt));
  const logo = escapeHtml(input.logoUrl);
  const appUrl = escapeHtml(input.appUrl);
  const subject = input.isResend
    ? "Your new COTS Monitor temporary password"
    : "Your COTS Monitor account is ready";
  const intro = input.isResend
    ? "An Administrator has sent you a new temporary password for COTS Monitor."
    : "An Administrator has created a COTS Monitor account for you.";

  const html = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHtml(subject)}</title>
</head>
<body style="margin:0;padding:0;background:#F4F6F8;font-family:Arial,Helvetica,sans-serif;color:${TEXT};">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F4F6F8;padding:24px 12px;">
<tr><td align="center">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#FFFFFF;border-radius:14px;overflow:hidden;">
<tr><td style="background:${DARK_TEAL};padding:22px 24px;" align="left">
<table role="presentation" cellpadding="0" cellspacing="0"><tr>
<td style="padding-right:12px;"><img src="${logo}" width="44" height="44" alt="COTS Monitor logo" style="display:block;border-radius:10px;background:#FFFFFF;"></td>
<td style="color:#FFFFFF;font-size:20px;font-weight:bold;">COTS Monitor</td>
</tr></table>
</td></tr>
<tr><td style="padding:28px 24px 8px 24px;">
<p style="margin:0 0 14px 0;font-size:16px;">Hello ${name},</p>
<p style="margin:0 0 18px 0;font-size:15px;line-height:1.5;">${intro} Use these details to sign in:</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#EAF4F3;border-radius:10px;">
<tr><td style="padding:16px 18px;font-size:14px;line-height:1.7;">
<div style="color:${MUTED};">Email</div>
<div style="font-weight:bold;word-break:break-all;">${email}</div>
<div style="color:${MUTED};margin-top:10px;">Temporary password</div>
<div style="font-family:'Courier New',Courier,monospace;font-size:20px;font-weight:bold;letter-spacing:1px;color:${DARK_TEAL};word-break:break-all;">${password}</div>
</td></tr>
</table>
<p style="margin:18px 0 6px 0;font-size:15px;font-weight:bold;">How to activate your account</p>
<ol style="margin:0 0 16px 20px;padding:0;font-size:14px;line-height:1.6;">
<li>Open the COTS Monitor app and sign in with the email and temporary password above.</li>
<li>Enter the verification code we email you to confirm this device.</li>
<li>Choose your own new password. You can use the app once it is saved.</li>
</ol>
<p style="margin:0 0 18px 0;font-size:14px;line-height:1.5;padding:12px 14px;border-left:4px solid #F6A623;background:#FFF8EC;">
This temporary password expires on <strong>${expires}</strong> and stops working as soon as you set your own password.
</p>
<table role="presentation" cellpadding="0" cellspacing="0" style="margin:0 0 22px 0;"><tr>
<td style="background:${TEAL};border-radius:10px;"><a href="${appUrl}" style="display:inline-block;padding:12px 22px;color:#FFFFFF;text-decoration:none;font-weight:bold;font-size:14px;">Get the COTS Monitor app</a></td>
</tr></table>
<p style="margin:0 0 8px 0;font-size:13px;line-height:1.5;color:${MUTED};">Never share this password. COTS Monitor staff will never ask for it. If you did not expect this email, you can ignore it.</p>
</td></tr>
<tr><td style="padding:16px 24px;background:#F7F9FA;font-size:12px;color:${MUTED};line-height:1.5;">
COTS Monitor &middot; Crown-of-thorns starfish monitoring, Davao Gulf<br>
This is an automated message. Please do not reply.
</td></tr>
</table>
</td></tr>
</table>
</body>
</html>`;

  const plain = [
    `Hello ${input.fullName},`,
    "",
    `${intro} Use these details to sign in:`,
    "",
    `Email: ${input.email}`,
    `Temporary password: ${input.temporaryPassword}`,
    "",
    "How to activate your account:",
    "1. Open the COTS Monitor app and sign in with the email and temporary password above.",
    "2. Enter the verification code we email you to confirm this device.",
    "3. Choose your own new password. You can use the app once it is saved.",
    "",
    `This temporary password expires on ${formatExpiry(input.expiresAt)} and stops working as soon as you set your own password.`,
    "",
    `Get the app: ${input.appUrl}`,
    "",
    "Never share this password. If you did not expect this email, you can ignore it.",
    "COTS Monitor - Crown-of-thorns starfish monitoring, Davao Gulf",
  ].join("\n");

  return { subject, html, text: plain };
}
