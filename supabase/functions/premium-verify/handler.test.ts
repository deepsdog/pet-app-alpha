// Run: deno test supabase/functions/premium-verify
import { type Deps, handle } from "./handler.ts";

function equal(actual: unknown, expected: unknown) {
  const [a, e] = [JSON.stringify(actual), JSON.stringify(expected)];
  if (a !== e) throw new Error(`expected ${e}, got ${a}`);
}
const USER = "11111111-1111-4111-8111-111111111111";
const DAY = 86_400_000;
const pem = async (alg: EcKeyGenParams | RsaHashedKeyGenParams) => {
  const pair = await crypto.subtle.generateKey(alg, true, ["sign", "verify"]) as CryptoKeyPair;
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  return `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----\n`;
};
const ec = await pem({ name: "ECDSA", namedCurve: "P-256" });
const rsa = await pem({
  name: "RSASSA-PKCS1-v1_5", modulusLength: 2048,
  publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256",
});
const jws = (p: unknown) => `h.${btoa(JSON.stringify(p)).replace(/=+$/, "")}.s`;
const res = (status: number, body: unknown) => new Response(JSON.stringify(body), { status });

type Over = {
  apple?: Record<string, unknown> | null; // transaction; null = unknown id
  sandboxOnly?: boolean;
  status?: number;
  renewal?: Record<string, unknown>;
  google?: Record<string, unknown> | number;
  applied?: string;
  stored?: unknown;
  secrets?: boolean;
  userStatus?: number;
};
function setup(over: Over = {}) {
  const calls: string[] = [];
  let applied: Record<string, unknown> | null = null;
  const deps: Deps = {
    supabaseUrl: "https://db.example",
    supabaseKey: "server-key",
    apple: over.secrets === false
      ? { issuerId: "", keyId: "", privateKey: "" }
      : { issuerId: "iss", keyId: "KEY", privateKey: ec },
    googleServiceAccount: over.secrets === false
      ? ""
      : JSON.stringify({ client_email: "a@b.example", private_key: rsa }),
    fetch: ((url: string, init?: RequestInit) => {
      const u = new URL(url);
      calls.push(u.host);
      if (u.pathname === "/auth/v1/user") {
        return Promise.resolve(res(over.userStatus ?? 200, { id: USER }));
      }
      if (u.pathname.endsWith("admin_subscription_ref")) return Promise.resolve(res(200, over.stored ?? null));
      if (u.pathname.endsWith("admin_apply_subscription")) {
        applied = JSON.parse(String(init?.body));
        return Promise.resolve(res(200, over.applied ?? "applied"));
      }
      if (u.host === "oauth2.googleapis.com") return Promise.resolve(res(200, { access_token: "t" }));
      if (u.host === "androidpublisher.googleapis.com") {
        return Promise.resolve(typeof over.google === "number" ? res(over.google, {}) : res(200, over.google));
      }
      const sandbox = u.host.includes("sandbox");
      if (over.apple === null || (over.sandboxOnly && !sandbox)) {
        return Promise.resolve(res(404, { errorCode: 4040010 }));
      }
      return Promise.resolve(res(200, {
        bundleId: "com.qodetech.kumpaw",
        environment: sandbox ? "Sandbox" : "Production",
        data: [{ lastTransactions: [{
          status: over.status ?? 1,
          signedTransactionInfo: jws({
            productId: "kumpaw_premium_monthly", originalTransactionId: "900",
            expiresDate: Date.now() + 30 * DAY, appAccountToken: USER, ...over.apple,
          }),
          signedRenewalInfo: jws({ autoRenewStatus: 1, ...over.renewal }),
        }] }],
      }));
    }) as typeof fetch,
  };
  return { deps, calls, applied: () => applied };
}
const post = (body: unknown, auth = "Bearer session") =>
  new Request("https://f.example", {
    method: "POST",
    headers: auth ? { authorization: auth } : {},
    body: JSON.stringify(body),
  });
const run = async (s: ReturnType<typeof setup>, body: unknown) => {
  const r = await handle(post(body), s.deps);
  return [r.status, await r.json()];
};
const ios = { provider: "app_store", reference: "901" };
const android = { provider: "play_store", reference: "tok/1" };
const play = (state: string, over: Record<string, unknown> = {}, days = 30) => ({
  subscriptionState: `SUBSCRIPTION_STATE_${state}`,
  lineItems: [{
    productId: "kumpaw_premium_yearly",
    expiryTime: new Date(Date.now() + days * DAY).toISOString(),
    autoRenewingPlan: { autoRenewEnabled: true },
  }],
  externalAccountIdentifiers: { obfuscatedExternalAccountId: USER },
  ...over,
});

Deno.test("needs a session", async () => {
  equal((await handle(post(ios, ""), setup().deps)).status, 401);
  equal((await run(setup({ userStatus: 403 }), ios))[0], 401);
});
Deno.test("Apple: active subscription is stored under its original id", async () => {
  const s = setup();
  equal(await run(s, ios), [200, { premium: true }]);
  const a = s.applied()!;
  equal([a.p_user, a.p_provider, a.p_ref, a.p_product, a.p_auto_renew, a.p_test, a.p_account],
    [USER, "app_store", "900", "kumpaw_premium_monthly", true, false, USER]);
});
Deno.test("Apple: test purchases come from sandbox", async () => {
  const s = setup({ sandboxOnly: true });
  equal(await run(s, ios), [200, { premium: true }]);
  equal(s.applied()!.p_test, true);
});
Deno.test("Apple: refunded and expired give nothing", async () => {
  equal(await run(setup({ status: 5, apple: { revocationDate: Date.now() - DAY } }), ios), [200, { premium: false }]);
  equal(await run(setup({ status: 2 }), ios), [200, { premium: false }]);
});
Deno.test("Apple: grace period counts", async () => {
  const s = setup({
    status: 4,
    apple: { expiresDate: Date.now() - DAY },
    renewal: { gracePeriodExpiresDate: Date.now() + DAY },
  });
  equal(await run(s, ios), [200, { premium: true }]);
});
Deno.test("Apple: unknown ids and other products are refused", async () => {
  equal(await run(setup({ apple: null }), ios), [400, { error: "invalid_purchase" }]);
  equal(await run(setup({ apple: { productId: "other" } }), ios), [400, { error: "invalid_purchase" }]);
  const s = setup();
  equal(await run(s, { provider: "app_store", reference: "../x" }), [400, { error: "invalid_purchase" }]);
  equal(s.calls, ["db.example"]);
});
Deno.test("Google: active, cancelled but paid, on hold", async () => {
  const s = setup({ google: play("ACTIVE") });
  equal(await run(s, android), [200, { premium: true }]);
  equal([s.applied()!.p_ref, s.applied()!.p_product], ["tok/1", "kumpaw_premium_yearly"]);
  equal(await run(setup({ google: play("CANCELED") }), android), [200, { premium: true }]);
  equal(await run(setup({ google: play("ON_HOLD") }), android), [200, { premium: false }]);
});
Deno.test("Google: pending is not stored, unknown tokens are refused", async () => {
  const s = setup({ google: play("PENDING") });
  equal(await run(s, android), [409, { error: "pending" }]);
  equal(s.applied(), null);
  equal(await run(setup({ google: 404 }), android), [400, { error: "invalid_purchase" }]);
  equal(await run(setup({ google: 403 }), android), [502, { error: "store_unavailable" }]);
});
Deno.test("a purchase of another account is refused", async () => {
  equal(await run(setup({ applied: "linked_elsewhere" }), ios), [409, { error: "linked_elsewhere" }]);
});
Deno.test("refresh uses the stored reference", async () => {
  equal(await run(setup(), { refresh: true }), [200, { premium: false }]);
  const s = setup({ stored: { provider: "app_store", reference: "900" } });
  equal(await run(s, { refresh: true }), [200, { premium: true }]);
});
Deno.test("without store keys", async () => {
  equal(await run(setup({ secrets: false }), ios), [503, { error: "not_configured" }]);
  equal(await run(setup({ secrets: false }), android), [503, { error: "not_configured" }]);
});
