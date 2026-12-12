import { createRecoveryHandler, RecoveryCrypto } from "./recovery.ts";
import { createBackend } from "./transport.ts";

declare const EdgeRuntime: { waitUntil(task: Promise<unknown>): void };

// Fail closed: no default project, signing key, sender, or live secret values.
const required = (name: string) => {
  const value = Deno.env.get(name)?.trim();
  if (!value) throw new Error("Recovery configuration unavailable");
  return value;
};
const template = await Deno.readTextFile(
  new URL("./recovery.html", import.meta.url),
);
const backend = createBackend({
  url: required("SUPABASE_URL"),
  serviceKey: required("SUPABASE_SERVICE_ROLE_KEY"),
  publicKey: required("SUPABASE_ANON_KEY"),
  mailKey: required("BREVO_API_KEY"),
  sender: required("BREVO_SENDER_EMAIL"),
  template,
}, (task) => EdgeRuntime.waitUntil(task));
Deno.serve(
  createRecoveryHandler(
    backend,
    await RecoveryCrypto.create(required("PASSWORD_RECOVERY_SECRET")),
  ),
);
