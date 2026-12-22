// send-push: delivers waiting notifications (migration 023) through Firebase
// Cloud Messaging. Called by the database (pg_net) right after an event and by
// the pg_cron job "kumpaw-push-retry". Takes no input: it claims the rows in
// private.push_outbox itself.
//
// The caller proves itself with x-push-token; the database compares it with
// the Vault secret push_hook_token (public.push_claim), so nothing is stored
// here for that.
//
// Deploy:  supabase functions deploy send-push --no-verify-jwt
// Secret:  FCM_SERVICE_ACCOUNT = full JSON of a Firebase service account key
//          (Supabase Dashboard > Edge Functions > Secrets). Never commit it.
// (SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided automatically.)
import { createClient } from "jsr:@supabase/supabase-js@2";
import { buildMessage, classify, finished, type Job, type Outcome } from "./message.ts";

type Account = { client_email: string; private_key: string; project_id: string };

const reply = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

const b64url = (data: Uint8Array | string) =>
  btoa(typeof data === "string" ? data : String.fromCharCode(...data))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

let cached: { token: string; until: number } | null = null;

async function accessToken(account: Account): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cached && cached.until > now + 60) return cached.token;
  const der = Uint8Array.from(
    atob(account.private_key.replace(/-----[^-]+-----/g, "").replace(/\s/g, "")),
    (c) => c.charCodeAt(0),
  );
  const key = await crypto.subtle.importKey(
    "pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"],
  );
  const unsigned = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" })) + "." + b64url(JSON.stringify({
    iss: account.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned));
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${unsigned}.${b64url(new Uint8Array(signature))}`,
    }),
  });
  if (!res.ok) throw new Error(`Google sign-in failed (HTTP ${res.status})`);
  const data = await res.json();
  cached = { token: data.access_token, until: now + Number(data.expires_in ?? 3600) };
  return cached.token;
}

async function send(job: Job, account: Account, token: string): Promise<Outcome> {
  try {
    const res = await fetch(`https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`, {
      method: "POST",
      headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
      body: JSON.stringify(buildMessage(job)),
    });
    const body = await res.json().catch(() => null);
    const outcome = classify(res.status, body);
    // Never log names or device ids.
    if (outcome !== "sent") {
      console.warn(`row ${job.id} ${job.platform}: ${outcome}, HTTP ${res.status} ${body?.error?.status ?? ""}`);
    }
    return outcome;
  } catch (_) {
    return "retry";
  }
}

Deno.serve(async (req) => {
  const hook = req.headers.get("x-push-token") ?? "";
  if (req.method !== "POST" || hook.length < 32) return reply(403, { error: "forbidden" });

  let account: Account;
  try {
    account = JSON.parse(Deno.env.get("FCM_SERVICE_ACCOUNT") ?? "");
    if (!account.client_email || !account.private_key || !account.project_id) throw new Error();
  } catch (_) {
    return reply(503, { error: "FCM_SERVICE_ACCOUNT is missing or not valid JSON" });
  }
  // Before claiming, so a Google outage does not use up the attempts.
  let token: string;
  try {
    token = await accessToken(account);
  } catch (e) {
    console.error((e as Error).message);
    return reply(502, { error: "Google sign-in failed" });
  }

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  const count = { sent: 0, dead: 0, drop: 0, retry: 0 };
  for (let round = 0; round < 10; round++) {
    const { data, error } = await db.rpc("push_claim", { token: hook, lim: 100 });
    if (error) {
      const forbidden = error.message === "forbidden";
      return reply(forbidden ? 403 : 500, { error: forbidden ? "forbidden" : error.message, ...count });
    }
    const jobs = (data ?? []) as Job[];
    if (jobs.length === 0) break;
    const results: { id: number; device: string; outcome: Outcome }[] = [];
    for (let i = 0; i < jobs.length; i += 25) {
      results.push(...await Promise.all(jobs.slice(i, i + 25).map(async (job) => ({
        id: job.id,
        device: job.device_id,
        outcome: await send(job, account, token),
      }))));
    }
    for (const r of results) count[r.outcome]++;
    const { error: failed } = await db.rpc("push_done", {
      token: hook,
      done: finished(results),
      dead: results.filter((r) => r.outcome === "dead").map((r) => r.device),
    });
    if (failed) return reply(500, { error: failed.message, ...count });
  }
  return reply(200, count);
});
