// send-email: notification emails (migration 042) through Resend. Called by
// the database (pg_net) for lost pets and by the pg_cron job "kumpaw-notify"
// for the daily summary. It takes no input: public.email_claim hands out who
// gets what, within the hourly and daily limits.
//
// The caller proves itself with x-push-token (Vault secret push_hook_token,
// compared in the database). The Resend key and the sender also come from the
// database (public.email_sender), so this function needs no secret of its own.
//
// POST ?unsubscribe=<code> (no token): turns the emails of that person off.
// Used by the button of mail apps (RFC 8058) and by berhenti-email.html.
//
// Deploy:  supabase functions deploy send-email --no-verify-jwt
// (SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided automatically.)
import { createClient } from "jsr:@supabase/supabase-js@2";
import { buildEmail, type EmailJob, type Sender } from "./email.ts";

const cors = { "access-control-allow-origin": "*", "access-control-allow-methods": "POST, OPTIONS" };
const reply = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "content-type": "application/json" } });

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

async function send(job: EmailJob, sender: Sender): Promise<boolean> {
  try {
    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        authorization: `Bearer ${sender.api_key}`,
        "content-type": "application/json",
        // The same rows in the same hour are one email, even after a timeout.
        "idempotency-key": `${job.ids.join("-").slice(0, 200)}-${new Date().toISOString().slice(0, 13)}`,
      },
      body: JSON.stringify(buildEmail(job, sender)),
    });
    await res.body?.cancel();
    // Never log names or addresses.
    if (!res.ok) console.warn(`email with ${job.items.length} items: HTTP ${res.status}`);
    return res.ok;
  } catch (_) {
    return false;
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply(405, { error: "method not allowed" });

  const code = new URL(req.url).searchParams.get("unsubscribe");
  if (code !== null) {
    if (!/^[0-9a-f-]{36}$/i.test(code)) return reply(404, { error: "unknown code" });
    const { data, error } = await db.rpc("email_unsubscribe", { code });
    if (error) return reply(500, { error: "try again later" });
    return data === true ? reply(200, { ok: true }) : reply(404, { error: "unknown code" });
  }

  const token = req.headers.get("x-push-token") ?? "";
  if (token.length < 32) return reply(403, { error: "forbidden" });
  const { data: senders, error } = await db.rpc("email_sender", { token });
  if (error) return reply(error.message === "forbidden" ? 403 : 500, { error: "not available" });
  const sender = (senders as Sender[])[0];
  if (!sender) return reply(200, { sent: 0, off: true });

  let sent = 0;
  let failed = 0;
  for (let round = 0; round < 3; round++) {
    const { data, error: e } = await db.rpc("email_claim", { token, lim: 20 });
    if (e) return reply(500, { error: e.message, sent, failed });
    const jobs = (data ?? []) as EmailJob[];
    if (jobs.length === 0) break;
    const back: number[] = [];
    // One at a time: Resend allows only a few requests per second.
    for (const job of jobs) {
      if (await send(job, sender)) sent++;
      else {
        failed++;
        back.push(...job.ids);
      }
      await new Promise((r) => setTimeout(r, 250));
    }
    if (back.length > 0) await db.rpc("email_failed", { token, ids: back });
  }
  return reply(200, { sent, failed });
});
