// DOKU (non-SNAP) request signing, checkout and status calls.
// Docs: https://developers.doku.com/get-started-with-doku-api/signature-component/non-snap
export type DokuConfig = {
  environment: "sandbox" | "production";
  clientId: string;
  secretKey: string;
};

const base64 = (b: ArrayBuffer) => btoa(String.fromCharCode(...new Uint8Array(b)));
const utf8 = (s: string) => new TextEncoder().encode(s);

/** Null until every secret is set, so the functions refuse to run half-configured. */
export function dokuConfig(env: (k: string) => string | undefined): DokuConfig | null {
  // Real money only when it is asked for by name.
  const environment = env("DOKU_ENV")?.trim() || "sandbox";
  const clientId = (env("DOKU_CLIENT_ID") ?? "").trim();
  const secretKey = (env("DOKU_SECRET_KEY") ?? "").trim();
  if ((environment !== "sandbox" && environment !== "production") || !clientId || !secretKey) return null;
  return { environment, clientId, secretKey };
}

export const dokuBase = (c: DokuConfig) =>
  c.environment === "production" ? "https://api.doku.com" : "https://api-sandbox.doku.com";

export const digest = async (body: string) => base64(await crypto.subtle.digest("SHA-256", utf8(body)));

/** `body` is null for GET requests (no Digest line). */
export async function signature(
  secret: string,
  h: { clientId: string; requestId: string; timestamp: string; target: string },
  body: string | null,
): Promise<string> {
  const lines = [
    `Client-Id:${h.clientId}`,
    `Request-Id:${h.requestId}`,
    `Request-Timestamp:${h.timestamp}`,
    `Request-Target:${h.target}`,
  ];
  if (body !== null) lines.push(`Digest:${await digest(body)}`);
  const key = await crypto.subtle.importKey("raw", utf8(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return "HMACSHA256=" + base64(await crypto.subtle.sign("HMAC", key, utf8(lines.join("\n"))));
}

export function sameText(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

async function call(c: DokuConfig, method: "GET" | "POST", target: string, body: string | null, f: typeof fetch) {
  const requestId = crypto.randomUUID();
  const timestamp = new Date().toISOString().replace(/\.\d{3}Z$/, "Z");
  const res = await f(dokuBase(c) + target, {
    method,
    headers: {
      "Client-Id": c.clientId,
      "Request-Id": requestId,
      "Request-Timestamp": timestamp,
      "Signature": await signature(c.secretKey, { clientId: c.clientId, requestId, timestamp, target }, body),
      ...(body === null ? {} : { "Content-Type": "application/json" }),
    },
    body: body ?? undefined,
    signal: AbortSignal.timeout(15000),
  });
  const text = await res.text();
  if (!res.ok) throw new Error(`DOKU HTTP ${res.status}: ${text.slice(0, 300)}`);
  return JSON.parse(text);
}

export type OnlinePayment = {
  invoice: string;
  environment: string;
  amount_idr: number;
  checkout_url: string | null;
};

export const checkoutMinutes = 60;

export const checkoutBody = (o: OnlinePayment, urls: { back: string; notify: string }) => ({
  order: {
    amount: o.amount_idr,
    invoice_number: o.invoice,
    currency: "IDR",
    callback_url: urls.back,
    callback_url_result: urls.back,
    language: "ID",
    auto_redirect: false,
  },
  payment: { payment_due_date: checkoutMinutes },
  additional_info: { override_notification_url: urls.notify },
});

export async function createCheckout(c: DokuConfig, body: unknown, f: typeof fetch = fetch): Promise<string> {
  const r = await call(c, "POST", "/checkout/v1/payment", JSON.stringify(body), f);
  const url = r?.response?.payment?.url;
  if (typeof url !== "string" || !/^https:\/\/([a-z0-9-]+\.)*doku\.com\//.test(url)) {
    throw new Error("DOKU returned no checkout page");
  }
  return url;
}

export async function orderStatus(c: DokuConfig, invoice: string, f: typeof fetch = fetch) {
  const r = await call(c, "GET", `/orders/v1/status/${encodeURIComponent(invoice)}`, null, f);
  return { invoice: r?.order?.invoice_number, amount: Number(r?.order?.amount), status: r?.transaction?.status };
}
