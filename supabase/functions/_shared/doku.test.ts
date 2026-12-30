// deno test supabase/functions/_shared   (no network, no keys)
import { createHash, createHmac } from "node:crypto";
import { strict as assert } from "node:assert";
import { type DokuConfig, dokuConfig, type OnlinePayment, signature } from "./doku.ts";
import { handleNotification } from "../payment-webhook/handler.ts";
import { type Deps, handleCheckout } from "../payment-checkout/handler.ts";

const config: DokuConfig = { environment: "sandbox", clientId: "BRN-TEST", secretKey: "SK-test" };
const path = "/functions/v1/payment-webhook";
const order: OnlinePayment = { invoice: "KMP1", environment: "sandbox", amount_idr: 199000, checkout_url: null };
const urls = { back: "https://kumpaw.id/", notify: "https://x.supabase.co" + path };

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
const paid = '{"order":{"invoice_number":"KMP1","amount":199000.00},"transaction":{"status":"SUCCESS"}}';

Deno.test("signature matches the documented algorithm", async () => {
  for (const body of [null, '{"a":"é"}']) {
    assert.equal(
      await signature(config.secretKey, { clientId: config.clientId, requestId: "r", timestamp: "t", target: "/x" }, body),
      reference("/x", "r", "t", body),
    );
  }
});

Deno.test("no or wrong secrets: functions stay closed", async () => {
  assert.equal(dokuConfig(() => undefined), null);
  assert.equal(dokuConfig((k) => (k === "DOKU_ENV" ? "live" : "x")), null);
  assert.equal(dokuConfig((k) => (k === "DOKU_ENV" ? undefined : "x"))?.environment, "sandbox");
  assert.equal(dokuConfig((k) => (k === "DOKU_ENV" ? "sandbox\n" : " x "))?.secretKey, "x");
  assert.equal((await handleNotification(notification(paid), null, path, () => assert.fail())).status, 501);
});

Deno.test("webhook: genuine, forged, altered, database down", async () => {
  const seen: unknown[] = [];
  const ok = await handleNotification(notification(paid), config, path, (p) => (seen.push(p), Promise.resolve("applied")));
  assert.equal(ok.status, 200);
  assert.deepEqual(seen, [{ p_invoice: "KMP1", p_environment: "sandbox", p_status: "SUCCESS", p_amount: 199000 }]);
  const good = reference(path, "r1", "2026-12-22T10:00:00Z", paid);
  for (const bad of [
    notification(paid, "HMACSHA256=AAAA"),
    notification(paid.replace("199000", "1"), good),
    notification(paid, good, "OTHER"),
  ]) assert.equal((await handleNotification(bad, config, path, () => assert.fail())).status, 401);
  assert.equal((await handleNotification(notification(paid), config, path, () => Promise.reject(new Error("down")))).status, 500);
});

// deno-lint-ignore no-explicit-any
type Calls = any[][];
function deps(o: OnlinePayment, reply: () => Response, calls: Calls = []): Deps {
  return {
    config,
    urls,
    asUser: (n, p) => (calls.push([n, p]), Promise.resolve(n === "start_online_payment" ? "id1" : ["KMP1"])),
    asService: (n, p) => (calls.push([n, p]), Promise.resolve(n === "online_payment_details" ? o : "applied")),
    fetch: ((u: string, init: RequestInit) => {
      const h = init.headers as Record<string, string>;
      const target = new URL(u).pathname;
      assert.equal(new URL(u).host, "api-sandbox.doku.com");
      assert.equal(h.Signature, reference(target, h["Request-Id"], h["Request-Timestamp"], (init.body as string) ?? null));
      calls.push(["doku", target, init.body && JSON.parse(init.body as string)]);
      return Promise.resolve(reply());
    }) as unknown as typeof fetch,
  };
}
const post = (body: unknown) => new Request("http://edge/x", { method: "POST", body: JSON.stringify(body) });
const create = { action: "create", payment: "b1" };

Deno.test("checkout: opens, reuses, rejects a foreign page, reports failure", async () => {
  const page = (url: string) => () => Response.json({ response: { payment: { url } } });
  let calls: Calls = [];
  let r = await handleCheckout(post(create), deps(order, page("https://sandbox.doku.com/c/1"), calls));
  assert.deepEqual(await r.json(), { url: "https://sandbox.doku.com/c/1" });
  const sent = calls.find((c) => c[0] === "doku")!;
  assert.equal(sent[1], "/checkout/v1/payment");
  assert.equal(sent[2].order.amount, 199000);
  assert.equal(sent[2].additional_info.override_notification_url, urls.notify);
  assert.deepEqual(calls.at(-1), ["attach_online_checkout", { p_id: "id1", p_url: "https://sandbox.doku.com/c/1", p_minutes: 60 }]);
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
  // Sandbox keys while the database is live (or the reverse): nothing is opened.
  r = await handleCheckout(post(create), deps({ ...order, environment: "production" }, () => assert.fail()));
  assert.equal(r.status, 502);
});

Deno.test("the database's refusal reaches the user", async () => {
  const d = deps(order, () => assert.fail());
  d.asUser = () => Promise.reject(new Error("Bill not found / Tagihan tidak ditemukan"));
  for (const action of ["create", "refresh"]) {
    const r = await handleCheckout(post({ action, payment: "x" }), d);
    assert.equal(r.status, 400);
    assert.equal((await r.json()).error, "Bill not found / Tagihan tidak ditemukan");
  }
});

Deno.test("refresh applies only SUCCESS", async () => {
  const status = (s: string) => () => Response.json({ order: { invoice_number: "KMP1", amount: "199000" }, transaction: { status: s } });
  const refresh = post({ action: "refresh", payment: null });
  let r = await handleCheckout(refresh.clone(), deps(order, status("PENDING")));
  assert.equal((await r.json()).paid, false);
  r = await handleCheckout(refresh.clone(), deps(order, () => new Response("{}", { status: 404 })));
  assert.equal((await r.json()).paid, false);
  const calls: Calls = [];
  r = await handleCheckout(refresh.clone(), deps(order, status("SUCCESS"), calls));
  assert.equal((await r.json()).paid, true);
  assert.equal(calls.at(-1)![1].p_amount, 199000);
});
