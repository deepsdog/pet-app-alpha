import {
  checkoutBody,
  checkoutMinutes,
  createCheckout,
  type DokuConfig,
  type OrderDetails,
  orderStatus,
} from "../_shared/doku.ts";

type Rpc = (name: string, params: Record<string, unknown>) => Promise<unknown>;
export type Deps = {
  config: DokuConfig | null;
  /** RPC with the caller's own JWT (row level security applies). */
  asUser: Rpc;
  /** True when the caller is the payer of the order. */
  ownsOrder: (id: string) => Promise<boolean>;
  asService: Rpc;
  urls: { back: string; notify: string };
  fetch?: typeof fetch;
};

const cors = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, x-client-info, apikey, content-type",
  "access-control-allow-methods": "POST, OPTIONS",
};
const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "content-type": "application/json" } });
const unavailable = "Payment page unavailable, try again later / Halaman pembayaran tidak tersedia, coba lagi nanti";

/**
 * POST {action: "create", kind: "booking"|"listing", target: uuid} -> {url}
 * POST {action: "refresh", order: uuid} -> {outcome}; asks DOKU directly, for
 * when a notification is late or lost.
 */
export async function handleCheckout(req: Request, d: Deps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  if (!d.config) return json(501, { error: "Online payment is not active yet / Pembayaran online belum aktif" });
  let input;
  try {
    input = await req.json();
  } catch {
    return json(400, { error: "invalid_json" });
  }

  if (input?.action === "refresh") {
    const id = String(input.order ?? "");
    if (!(await d.ownsOrder(id))) return json(404, { error: "not_found" });
    const o = (await d.asService("payment_checkout_details", { p_order: id })) as OrderDetails;
    if (o.status !== "pending" || o.environment !== d.config.environment) return json(200, { outcome: o.status });
    try {
      const s = await orderStatus(d.config, o.invoice_number, d.fetch);
      if (s.status !== "SUCCESS" || s.invoice !== o.invoice_number) return json(200, { outcome: "pending" });
      const outcome = await d.asService("apply_payment", {
        p_request_id: `status:${o.invoice_number}`,
        p_invoice: o.invoice_number,
        p_environment: d.config.environment,
        p_status: "SUCCESS",
        p_amount: s.amount,
      });
      return json(200, { outcome });
    } catch (e) {
      // DOKU has no record until the customer picks a payment method.
      console.warn("status check failed", o.invoice_number, e);
      return json(200, { outcome: "pending" });
    }
  }

  if (input?.action !== "create") return json(400, { error: "invalid_action" });
  let id: string;
  try {
    id = (await d.asUser("create_payment_order", { order_kind: input.kind, target: input.target })) as string;
  } catch (e) {
    return json(400, { error: e instanceof Error ? e.message : unavailable });
  }
  const o = (await d.asService("payment_checkout_details", { p_order: id })) as OrderDetails;
  if (o.checkout_url) return json(200, { url: o.checkout_url });
  try {
    if (o.environment !== d.config.environment) throw new Error("payments_mode and DOKU_ENV differ");
    const url = await createCheckout(d.config, checkoutBody(d.config, o, d.urls), d.fetch);
    await d.asService("attach_payment_checkout", {
      p_order: id,
      p_url: url,
      p_expires_at: new Date(Date.now() + checkoutMinutes * 60000).toISOString(),
    });
    return json(200, { url });
  } catch (e) {
    console.error("checkout failed", o.invoice_number, e);
    await d.asService("attach_payment_checkout", { p_order: id, p_url: null, p_expires_at: null });
    return json(502, { error: unavailable });
  }
}
