import { checkoutBody, checkoutMinutes, createCheckout, type DokuConfig, type OnlinePayment, orderStatus } from "../_shared/doku.ts";
import type { Rpc } from "../_shared/rpc.ts";

export type Deps = {
  config: DokuConfig | null;
  /** With the caller's own session: the database checks who may pay what. */
  asUser: Rpc;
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
const message = (e: unknown) => (e instanceof Error ? e.message : unavailable);

/**
 * POST {action: "create", payment: uuid|null} -> {url}   (null: administrator's test)
 * POST {action: "refresh", payment: uuid|null} -> {paid}  asks DOKU directly,
 * for when a notification is late or lost.
 */
export async function handleCheckout(req: Request, d: Deps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const config = d.config;
  if (!config) return json(501, { error: "Online payment is not active yet / Pembayaran online belum aktif" });
  let input;
  try {
    input = await req.json();
  } catch {
    return json(400, { error: "invalid_json" });
  }
  const payment = input?.payment ?? null;

  if (input?.action === "refresh") {
    let invoices: string[];
    try {
      invoices = (await d.asUser("my_pending_online_payments", { payment })) as string[];
    } catch (e) {
      return json(400, { error: message(e) });
    }
    let paid = false;
    for (const invoice of invoices) {
      try {
        const s = await orderStatus(config, invoice, d.fetch);
        if (s.status !== "SUCCESS" || s.invoice !== invoice) continue;
        const outcome = await d.asService("apply_online_payment", {
          p_invoice: invoice,
          p_environment: config.environment,
          p_status: "SUCCESS",
          p_amount: s.amount,
        });
        if (outcome === "applied" || outcome === "duplicate") paid = true;
      } catch (e) {
        // DOKU has no record until a payment method has been chosen.
        console.warn("status check failed", invoice, message(e));
      }
    }
    return json(200, { paid });
  }

  if (input?.action !== "create") return json(400, { error: "invalid_action" });
  let id: string;
  try {
    id = (await d.asUser("start_online_payment", { payment })) as string;
  } catch (e) {
    return json(400, { error: message(e) });
  }
  try {
    const o = (await d.asService("online_payment_details", { p_id: id })) as OnlinePayment;
    if (o.environment !== config.environment) throw new Error("payments_mode and DOKU_ENV differ");
    if (o.checkout_url) return json(200, { url: o.checkout_url });
    const url = await createCheckout(config, checkoutBody(o, d.urls), d.fetch);
    await d.asService("attach_online_checkout", { p_id: id, p_url: url, p_minutes: checkoutMinutes });
    return json(200, { url });
  } catch (e) {
    console.error("checkout failed", id, message(e));
    await d.asService("attach_online_checkout", { p_id: id, p_url: null, p_minutes: 0 }).catch(() => {});
    return json(502, { error: unavailable });
  }
}
