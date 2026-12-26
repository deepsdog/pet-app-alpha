// deno test supabase/functions/tests   (no network, no keys)
import { createHash, createHmac } from "node:crypto";
import { strict as assert } from "node:assert";
import { checkoutBody, type DokuConfig, dokuConfig, type OrderDetails, signature } from "../_shared/doku.ts";
import { handleNotification } from "../payment-webhook/handler.ts";
import { type Deps, handleCheckout } from "../payment-checkout/handler.ts";

const config: DokuConfig = {
  environment: "sandbox",
  clientId: "BRN-TEST",
  secretKey: "SK-test",
  platformSettlementId: "SBS-KUMPAW",
};
const path = "/functions/v1/payment-webhook";
const order: OrderDetails = {
  invoice_number: "KMP1",
  environment: "sandbox",
  kind: "booking",
  amount_idr: 150000,
  commission_rate: 0.125,
  status: "pending",
  checkout_url: null,
  merchant_settlement_id: "SBS-KLINIK",
};
const urls = { back: "https://kumpaw.pages.dev/", notify: "https://x.supabase.co" + path };

// Independent implementation of the documented algorithm.
function reference(target: string, id: string, ts: string, body: string | null) {
  let s = `Client-Id:${config.clientId}\nRequest-Id:${id}\nRequest-Timestamp:${ts}\nRequest-Target:${target}`;
  if (body !== null) s += "\nDigest:" + createHash("sha256").update(body).digest("base64");
  return "HMACSHA256=" + createHmac("sha256", config.secretKey).update(s).digest("base64");
}

const notification = (body: string, sig?: string, client = config.clientId) =>
  new Request("http://edge/payment-webhook", {
    method: "POST",
    body,
    headers: {
      "Client-Id": client,
      "Request-Id": "r1",
      "Request-Timestamp": "2026-12-22T10:00:00Z",
      "Signature": sig ?? reference(path, "r1", "2026-12-22T10:00:00Z", body),
    },
  });
const paid = JSON.stringify({ order: { invoice_number: "KMP1", amount: 150000 }, transaction: { status: "SUCCESS" } });

Deno.test("signature matches the documented algorithm", async () => {
  for (const body of [null, '{"a":"é"}']) {
    assert.equal(
      await signature(config.secretKey, { clientId: config.clientId, requestId: "r", timestamp: "t", target: "/x" }, body),
      reference("/x", "r", "t", body),
    );
  }
});

Deno.test("no secrets: functions stay closed", async () => {
  assert.equal(dokuConfig(() => undefined), null);
  assert.equal(dokuConfig((k) => (k === "DOKU_ENV" ? "live" : "x")), null);
  const r = await handleNotification(notification(paid), null, path, () => assert.fail());
  assert.equal(r.status, 501);
});

Deno.test("webhook: genuine, forged, altered, database down", async () => {
  const seen: unknown[] = [];
  const ok = await handleNotification(notification(paid), config, path, (p) => {
    seen.push(p);
    return Promise.resolve("applied");
  });
  assert.equal(ok.status, 200);
  assert.deepEqual(seen, [
    { p_request_id: "r1", p_invoice: "KMP1", p_environment: "sandbox", p_status: "SUCCESS", p_amount: 150000 },
  ]);
  const good = reference(path, "r1", "2026-12-22T10:00:00Z", paid);
  const never = () => assert.fail("must not reach the database");
  for (const bad of [
    notification(paid, "HMACSHA256=AAAA"),
    notification(paid.replace("150000", "1"), good),
    notification(paid, good, "OTHER"),
  ]) assert.equal((await handleNotification(bad, config, path, never)).status, 401);
  const down = await handleNotification(notification(paid), config, path, () => Promise.reject(new Error("down")));
  assert.equal(down.status, 500);
});

Deno.test("booking money is split, listing money is not", () => {
  const b = checkoutBody(config, order, urls) as any;
  assert.deepEqual(b.additional_info.settlement, [
    { bank_account_settlement_id: "SBS-KLINIK", value: "87.5", type: "PERCENTAGE" },
    { bank_account_settlement_id: "SBS-KUMPAW", value: "12.5", type: "PERCENTAGE" },
  ]);
  const l = checkoutBody(config, { ...order, kind: "listing", merchant_settlement_id: null }, urls) as any;
  assert.equal(l.additional_info.settlement, undefined);
  assert.throws(() => checkoutBody(config, { ...order, merchant_settlement_id: null }, urls));
});

function deps(o: OrderDetails, reply: () => Response, calls: unknown[][] = []): Deps {
  return {
    config,
    urls,
    ownsOrder: (id) => Promise.resolve(id === "mine"),
    asUser: (n, p) => (calls.push([n, p]), Promise.resolve("id1")),
    asService: (n, p) => (calls.push([n, p]), Promise.resolve(n === "payment_checkout_details" ? o : "applied")),
    fetch: ((u: string, init: RequestInit) => {
      const h = init.headers as Record<string, string>;
      const target = new URL(u).pathname;
      assert.equal(new URL(u).host, "api-sandbox.doku.com");
      assert.equal(h.Signature, reference(target, h["Request-Id"], h["Request-Timestamp"], (init.body as string) ?? null));
      calls.push(["doku", target]);
      return Promise.resolve(reply());
    }) as unknown as typeof fetch,
  };
}
const post = (body: unknown) => new Request("http://edge/x", { method: "POST", body: JSON.stringify(body) });

Deno.test("checkout: opens page, reuses page, rejects foreign page, reports failure", async () => {
  const create = { action: "create", kind: "booking", target: "b1" };
  const page = (url: string) => () => Response.json({ response: { payment: { url } } });
  let calls: any[][] = [];
  let r = await handleCheckout(post(create), deps(order, page("https://sandbox.doku.com/c/1"), calls));
  assert.deepEqual(await r.json(), { url: "https://sandbox.doku.com/c/1" });
  assert.equal(calls.at(-1)![0], "attach_payment_checkout");
  calls = [];
  r = await handleCheckout(post(create), deps({ ...order, checkout_url: "https://doku.com/old" }, page(""), calls));
  assert.equal((await r.json()).url, "https://doku.com/old");
  assert.ok(!calls.some((c) => c[0] === "doku"));
  for (const reply of [page("https://doku.com.evil.example/"), () => new Response("no", { status: 400 })]) {
    calls = [];
    r = await handleCheckout(post(create), deps(order, reply, calls));
    assert.equal(r.status, 502);
    assert.equal(calls.at(-1)![1].p_url, null);
  }
  r = await handleCheckout(post(create), deps({ ...order, environment: "production" }, () => assert.fail()));
  assert.equal(r.status, 502);
});

Deno.test("refresh: only the payer, only SUCCESS is applied", async () => {
  const status = (s: string) => () =>
    Response.json({ order: { invoice_number: "KMP1", amount: 150000 }, transaction: { status: s } });
  let r = await handleCheckout(post({ action: "refresh", order: "other" }), deps(order, () => assert.fail()));
  assert.equal(r.status, 404);
  r = await handleCheckout(post({ action: "refresh", order: "mine" }), deps(order, status("PENDING")));
  assert.equal((await r.json()).outcome, "pending");
  const calls: any[][] = [];
  r = await handleCheckout(post({ action: "refresh", order: "mine" }), deps(order, status("SUCCESS"), calls));
  assert.equal((await r.json()).outcome, "applied");
  assert.equal(calls.at(-1)![1].p_amount, 150000);
});
