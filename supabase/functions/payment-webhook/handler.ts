import { type DokuConfig, sameText, signature } from "../_shared/doku.ts";

export type Apply = (p: {
  p_request_id: string;
  p_invoice: string;
  p_environment: string;
  p_status: string;
  p_amount: number;
}) => Promise<string>;

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

/** `path` is the public path of the notification URL, which DOKU signs. */
export async function handleNotification(
  req: Request,
  config: DokuConfig | null,
  path: string,
  apply: Apply,
): Promise<Response> {
  if (!config) return json(501, { error: "payments_not_enabled" });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const raw = await req.text();
  const h = (k: string) => req.headers.get(k) ?? "";
  const expected = await signature(
    config.secretKey,
    { clientId: config.clientId, requestId: h("Request-Id"), timestamp: h("Request-Timestamp"), target: path },
    raw,
  );
  if (!h("Request-Id") || h("Client-Id") !== config.clientId || !sameText(h("Signature"), expected)) {
    return json(401, { error: "invalid_signature" });
  }
  let n;
  try {
    n = JSON.parse(raw);
  } catch {
    return json(400, { error: "invalid_json" });
  }
  const invoice = n?.order?.invoice_number;
  const amount = Number(n?.order?.amount);
  if (typeof invoice !== "string" || !Number.isInteger(amount)) return json(400, { error: "invalid_order" });
  try {
    const outcome = await apply({
      p_request_id: h("Request-Id"),
      p_invoice: invoice,
      p_environment: config.environment,
      p_status: String(n?.transaction?.status ?? ""),
      p_amount: amount,
    });
    if (!["applied", "duplicate", "ignored"].includes(outcome)) console.warn("payment needs attention", invoice, outcome);
    return json(200, { outcome });
  } catch (e) {
    // Not 2xx, so DOKU sends the notification again.
    console.error("payment not saved", invoice, e);
    return json(500, { error: "not_saved" });
  }
}
