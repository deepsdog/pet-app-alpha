// send-otp — Supabase Auth "Send SMS" hook: sends the phone verification code
// through WhatsApp (Meta Cloud API, authentication template).
//
// Only phone *changes* of an existing account are served (verify my number).
// Sign-up and sign-in by phone are refused, and every message first needs a
// permit from public.phone_code_permit (on/off switch, limits, cost ceiling).
//
// Setup: docs/PHONE_VERIFICATION.md. Secrets:
//   SEND_SMS_HOOK_SECRET      from Dashboard > Auth > Hooks (v1,whsec_...)
//   WHATSAPP_TOKEN            permanent system-user token
//   WHATSAPP_PHONE_NUMBER_ID  sender number id
//   WHATSAPP_TEMPLATE         template name (default kumpaw_kode)
//   WHATSAPP_TEMPLATE_LANG    template language (default id)
//   WHATSAPP_API_VERSION      Graph API version, e.g. v25.0
//   WHATSAPP_ACCOUNT_ID       optional: Messaging (WhatsApp Business) account id;
//                             needed when the token reaches several accounts
// Never log the code or the number.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { Webhook } from "npm:standardwebhooks@1.0.0";
import { codeRequest, whatsappMessage } from "./message.ts";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
// Shape Supabase Auth expects. The HTTP status must be 200: with any other one
// Auth ignores the body and the app only gets "Unexpected status code".
const refuse = (http_code: number, message: string) => json({ error: { http_code, message } });
const FAILED = "Code could not be sent, try again later / Kode tidak dapat dikirim, coba lagi nanti";

Deno.serve(async (req) => {
  const secret = (Deno.env.get("SEND_SMS_HOOK_SECRET") ?? "").replace("v1,whsec_", "");
  if (req.method !== "POST" || secret.length < 16) return refuse(403, "Forbidden");
  const raw = await req.text();
  let payload: unknown;
  try {
    payload = new Webhook(secret).verify(raw, Object.fromEntries(req.headers));
  } catch {
    return refuse(401, "Invalid signature");
  }

  const wanted = codeRequest(payload);
  if (!wanted) {
    return refuse(403, "Sign-in by phone is not available / Masuk dengan nomor HP tidak tersedia");
  }
  const token = Deno.env.get("WHATSAPP_TOKEN");
  const sender = Deno.env.get("WHATSAPP_PHONE_NUMBER_ID");
  const version = Deno.env.get("WHATSAPP_API_VERSION");
  if (!token || !sender || !version) {
    console.error("send-otp: WHATSAPP_* secrets missing");
    return refuse(503, FAILED);
  }

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  const { data: permit, error } = await db.rpc("phone_code_permit", { p_user: wanted.userId, p_phone: wanted.phone });
  if (error) {
    console.error("send-otp: permit failed", error.code);
    return refuse(503, FAILED);
  }
  if (permit !== "ok") return refuse(429, String(permit));

  try {
    // Supabase Auth waits 5 seconds for a hook.
    const res = await fetch(`https://graph.facebook.com/${version}/${sender}/messages`, {
      method: "POST",
      headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
      body: JSON.stringify(whatsappMessage(
        wanted,
        Deno.env.get("WHATSAPP_TEMPLATE") ?? "kumpaw_kode",
        Deno.env.get("WHATSAPP_TEMPLATE_LANG") ?? "id",
        Deno.env.get("WHATSAPP_ACCOUNT_ID"),
      )),
      signal: AbortSignal.timeout(3500),
    });
    if (!res.ok) {
      const e = await res.json().catch(() => null);
      console.error("send-otp: WhatsApp refused", res.status, e?.error?.code, "subcode", e?.error?.error_subcode, "trace", e?.error?.fbtrace_id);
      return refuse(502, FAILED);
    }
  } catch (e) {
    console.error("send-otp: WhatsApp unreachable", (e as Error).name);
    return refuse(502, FAILED);
  }
  return json({});
});
