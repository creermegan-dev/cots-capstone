import { assert, assertEquals, assertMatch, assertThrows } from "jsr:@std/assert@1";

import {
  buildCredentialsEmail,
  formatExpiry,
  generateTemporaryPassword,
  validateNewAccount,
} from "./temporary_credentials.ts";

Deno.test("temporary passwords are strong, readable, and unique", () => {
  const seen = new Set<string>();
  for (let i = 0; i < 2000; i++) {
    const p = generateTemporaryPassword();
    assertEquals(p.length, 14);
    assertMatch(p, /[A-Z]/);
    assertMatch(p, /[a-z]/);
    assertMatch(p, /[2-9]/);
    assertMatch(p, /[!@#$%*\-_=+?]/);
    assert(!/[0O1lI]/.test(p), "no look-alike characters");
    seen.add(p);
  }
  assertEquals(seen.size, 2000);
  assertThrows(() => generateTemporaryPassword(8));
});

Deno.test("new account input is validated and normalized", () => {
  assertEquals(validateNewAccount({ email: "bad", full_name: "Ana Cruz" }).ok, false);
  assertEquals(validateNewAccount({ email: "a@b.co", full_name: "A" }).ok, false);
  const result = validateNewAccount({
    email: "  Ana@Example.COM ",
    full_name: " Ana Cruz ",
    phone: 5,
  });
  assert(result.ok);
  assertEquals(result.value.email, "ana@example.com");
  assertEquals(result.value.fullName, "Ana Cruz");
  assertEquals(result.value.phone, "");
});

Deno.test("credentials email is branded and escapes user text", () => {
  const mail = buildCredentialsEmail({
    fullName: "<b>Ana</b>",
    email: "ana@example.com",
    temporaryPassword: "Ab3!<x>",
    expiresAt: new Date("2026-11-29T07:15:00Z"),
    logoUrl: "https://example.invalid/logo.png",
    appUrl: "https://example.invalid/app",
  });
  assert(!mail.html.includes("<b>Ana</b>"));
  assert(mail.html.includes("&lt;b&gt;Ana&lt;/b&gt;"));
  assert(mail.html.includes("Ab3!&lt;x&gt;"));
  assert(mail.html.includes("COTS Monitor"));
  assert(mail.html.includes("https://example.invalid/logo.png"));
  assert(mail.text.includes("Temporary password: Ab3!<x>"));
  assertEquals(mail.subject, "Your COTS Monitor account is ready");
  assertEquals(formatExpiry(new Date("2026-11-29T07:15:00Z")), "Nov 29, 2026, 3:15 PM (PHT)");
});
