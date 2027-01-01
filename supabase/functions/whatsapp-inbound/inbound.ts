export type Inbound = { to: string; from: string | null; text: string };

const digits = (v: unknown) => String(v ?? "").replace(/[^0-9]/g, "");

// Codes of Legaline, another app of the owner that shares this number. Its
// messages are not Kumpaw's: dropped here, before anything else sees them.
const otherApp = /LGL-[0-9A-F]{10}/i;

/** Text messages in a WhatsApp webhook. `from` is null when WhatsApp hides the
 * sender's number (usernames): only from_user_id is present then. */
export function inboundTexts(payload: unknown): Inbound[] {
  // deno-lint-ignore no-explicit-any
  const p = payload as any;
  if (p?.object !== "whatsapp_business_account") return [];
  const out: Inbound[] = [];
  for (const entry of p.entry ?? []) {
    for (const change of entry?.changes ?? []) {
      if (change?.field !== "messages") continue;
      const to = digits(change.value?.metadata?.display_phone_number);
      for (const m of change.value?.messages ?? []) {
        if (m?.type !== "text" || typeof m.text?.body !== "string") continue;
        if (otherApp.test(m.text.body)) continue;
        out.push({ to, from: digits(m.from) || null, text: m.text.body });
      }
    }
  }
  return out;
}

/** Checks X-Hub-Signature-256 (HMAC-SHA256 of the raw body, app secret). */
export async function signedByMeta(secret: string, raw: Uint8Array, header: string | null): Promise<boolean> {
  const hex = /^sha256=([0-9a-f]{64})$/i.exec(header ?? "")?.[1];
  if (!secret || !hex) return false;
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  const sig = Uint8Array.from(hex.match(/../g)!, (h) => parseInt(h, 16));
  return await crypto.subtle.verify("HMAC", key, sig, raw as BufferSource); // constant time
}
