// whatsapp-inbound — Meta webhook for messages sent TO Kumpaw's WhatsApp
// number. The only use: verify a user's own phone number for free. The user
// sends the code shown in the app; receive_phone_claim matches it and stores
// the sender's number on that account. Kumpaw never replies (replies cost).
//
// Setup: docs/PHONE_VERIFICATION.md. Secrets:
//   WHATSAPP_APP_SECRET            App secret of the Meta app
//   WHATSAPP_WEBHOOK_VERIFY_TOKEN  the text also entered in Meta's webhook form
// Never log message texts, codes, or numbers.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { inboundTexts, signedByMeta } from "./inbound.ts";

Deno.serve(async (req) => {
  const secret = Deno.env.get("WHATSAPP_APP_SECRET") ?? "";
  const verifyToken = Deno.env.get("WHATSAPP_WEBHOOK_VERIFY_TOKEN") ?? "";

  if (req.method === "GET") {
    const q = new URL(req.url).searchParams;
    const ok = verifyToken.length >= 16 && q.get("hub.mode") === "subscribe" && q.get("hub.verify_token") === verifyToken;
    return new Response(ok ? q.get("hub.challenge") ?? "" : "Forbidden", {
      status: ok ? 200 : 403,
      headers: { "content-type": "text/plain" },
    });
  }
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  const raw = new Uint8Array(await req.arrayBuffer());
  if (!await signedByMeta(secret, raw, req.headers.get("x-hub-signature-256"))) {
    return new Response("Invalid signature", { status: 401 });
  }
  let payload: unknown;
  try {
    payload = JSON.parse(new TextDecoder().decode(raw));
  } catch {
    return new Response("Bad request", { status: 400 });
  }

  const messages = inboundTexts(payload);
  if (messages.length > 0) {
    const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false },
    });
    for (const m of messages) {
      const { error } = await db.rpc("receive_phone_claim", { p_to: m.to, p_from: m.from, p_text: m.text });
      if (error) {
        console.error("whatsapp-inbound: receive_phone_claim failed", error.code);
        // Meta sends the message again; a code already used is ignored.
        return new Response("Try again", { status: 500 });
      }
    }
  }
  return new Response("ok");
});
