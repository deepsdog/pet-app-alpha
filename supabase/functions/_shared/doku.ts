// DOKU (non-SNAP) request signing, checkout and status calls.
// Docs: https://developers.doku.com/get-started-with-doku-api/signature-component/non-snap
export type DokuConfig = {
  environment: "sandbox" | "production";
  clientId: string;
  secretKey: string;
  /** Kumpaw's own DOKU Bank Settlement ID (receives the commission). */
  platformSettlementId: string;
};

const base64 = (b: ArrayBuffer) => btoa(String.fromCharCode(...new Uint8Array(b)));
const utf8 = (s: string) => new TextEncoder().encode(s);

/** Null until every secret is set, so the functions refuse to run half-configured. */
export function dokuConfig(env: (k: string) => string | undefined): DokuConfig | null {
  const environment = env("DOKU_ENV");
  const clientId = env("DOKU_CLIENT_ID") ?? "";
  const secretKey = env("DOKU_SECRET_KEY") ?? "";
  if ((environment !== "sandbox" && environment !== "production") || !clientId || !secretKey) return null;
  return { environment, clientId, secretKey, platformSettlementId: env("DOKU_PLATFORM_SETTLEMENT_ID") ?? "" };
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

export type OrderDetails = {
  invoice_number: string;
  environment: string;
  kind: "booking" | "listing";
  amount_idr: number;
  commission_rate: number;
  status: string;
  checkout_url: string | null;
  merchant_settlement_id: string | null;
};

export const checkoutMinutes = 60;

/** Booking money is split by DOKU: the business gets its share directly. */
export function checkoutBody(c: DokuConfig, o: OrderDetails, urls: { back: string; notify: string }) {
  const body: Record<string, unknown> = {
    order: {
      amount: o.amount_idr,
      invoice_number: o.invoice_number,
      currency: "IDR",
      callback_url: urls.back,
      auto_redirect: false,
    },
    payment: { payment_due_date: checkoutMinutes },
  };
  const info: Record<string, unknown> = { override_notification_url: urls.notify };
  if (o.kind === "booking") {
    if (!c.platformSettlementId || !o.merchant_settlement_id) throw new Error("split settlement not configured");
    // One decimal: commission_rate has three decimals (0.125 = 12.5 %).
    const ours = Math.round(o.commission_rate * 1000) / 10;
    const theirs = Math.round((100 - ours) * 10) / 10;
    info.settlement = [
      { bank_account_settlement_id: o.merchant_settlement_id, value: String(theirs), type: "PERCENTAGE" },
      ...(ours > 0 ? [{ bank_account_settlement_id: c.platformSettlementId, value: String(ours), type: "PERCENTAGE" }] : []),
    ];
  }
  body.additional_info = info;
  return body;
}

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
