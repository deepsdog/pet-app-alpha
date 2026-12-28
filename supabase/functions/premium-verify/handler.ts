// Logic of the premium-verify Edge Function, separate from index.ts so it can
// be tested without a server (handler.test.ts).
//
// Body: {"provider": "app_store", "reference": "<transaction id>"}
//       {"provider": "play_store", "reference": "<purchase token>"}
//       {"refresh": true}  check the stored subscription again
// Answer: {"premium": bool} or {"error": code}.

const APP_ID = "com.qodetech.kumpaw"; // bundle ID and package name
const PRODUCTS = ["kumpaw_premium_monthly", "kumpaw_premium_yearly"];

export type Deps = {
  supabaseUrl: string;
  supabaseKey: string;
  apple: { issuerId: string; keyId: string; privateKey: string };
  googleServiceAccount: string; // JSON key file
  fetch: typeof fetch;
};

type Provider = "app_store" | "play_store";

/** What the store says about one subscription. */
type StoreAnswer = {
  reference: string;
  product: string;
  until: number; // ms; in the past when nothing is paid
  autoRenew: boolean;
  test: boolean;
  account: string | null; // Kumpaw user id given at the purchase
};

class Refused extends Error {
  constructor(readonly status: number, readonly code: string) {
    super(code);
  }
}

const cors = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, x-client-info, apikey, content-type",
  "access-control-allow-methods": "POST, OPTIONS",
};

function json(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "content-type": "application/json" },
  });
}

function b64url(data: Uint8Array | string): string {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : data;
  return btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function pemToDer(text: string): Uint8Array<ArrayBuffer> {
  const body = text.replace(/-----[^-]+-----/g, "").replace(/\\n|[^A-Za-z0-9+/=]/g, "");
  return Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
}

async function signJwt(
  alg: "ES256" | "RS256",
  pem: string,
  header: Record<string, unknown>,
  claims: Record<string, unknown>,
): Promise<string> {
  const importAs = alg === "ES256"
    ? { name: "ECDSA", namedCurve: "P-256" }
    : { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" };
  const signAs = alg === "ES256" ? { name: "ECDSA", hash: "SHA-256" } : { name: "RSASSA-PKCS1-v1_5" };
  const key = await crypto.subtle.importKey("pkcs8", pemToDer(pem), importAs, false, ["sign"]);
  const input = b64url(JSON.stringify({ alg, typ: "JWT", ...header })) + "." +
    b64url(JSON.stringify(claims));
  const sig = await crypto.subtle.sign(signAs, key, new TextEncoder().encode(input));
  return `${input}.${b64url(new Uint8Array(sig))}`;
}

/** Payload of a JWS received directly from Apple over TLS. */
function payload(jws: unknown): Record<string, unknown> {
  const part = String(jws).split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
  const bytes = Uint8Array.from(atob(part), (c) => c.charCodeAt(0));
  return JSON.parse(new TextDecoder().decode(bytes));
}

const uuid = (v: unknown): string | null =>
  typeof v === "string" && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(v)
    ? v.toLowerCase()
    : null;

const timeout = () => AbortSignal.timeout(10_000);

// App Store Server API, "Get All Subscription Statuses".
async function askApple(transactionId: string, deps: Deps): Promise<StoreAnswer> {
  const { issuerId, keyId, privateKey } = deps.apple;
  if (!issuerId || !keyId || !privateKey) throw new Refused(503, "not_configured");
  if (!/^\d{1,30}$/.test(transactionId)) throw new Refused(400, "invalid_purchase");
  const iat = Math.floor(Date.now() / 1000);
  const token = await signJwt("ES256", privateKey, { kid: keyId }, {
    iss: issuerId, iat, exp: iat + 300, aud: "appstoreconnect-v1", bid: APP_ID,
  });
  // Production first; test purchases (TestFlight, App Review) are in sandbox.
  for (const host of ["api.storekit.apple.com", "api.storekit-sandbox.apple.com"]) {
    const res = await deps.fetch(`https://${host}/inApps/v1/subscriptions/${transactionId}`, {
      headers: { authorization: `Bearer ${token}` },
      signal: timeout(),
    });
    const body = await res.json().catch(() => ({})) as Record<string, unknown>;
    if (res.status === 404 && body.errorCode === 4040010) continue;
    if (res.status === 400) throw new Refused(400, "invalid_purchase");
    if (!res.ok) {
      console.error("premium-verify: Apple", res.status, body.errorCode);
      throw new Refused(502, "store_unavailable");
    }
    if (body.bundleId !== APP_ID) throw new Refused(400, "invalid_purchase");
    let best: StoreAnswer | null = null;
    for (const group of (body.data ?? []) as { lastTransactions?: Record<string, unknown>[] }[]) {
      for (const last of group.lastTransactions ?? []) {
        const t = payload(last.signedTransactionInfo);
        const r = payload(last.signedRenewalInfo);
        if (!PRODUCTS.includes(String(t.productId))) continue;
        // 1 active, 4 billing grace period; expired, billing retry and
        // revoked (refunded) give nothing.
        let until = Number(t.expiresDate);
        if (last.status === 4) until = Math.max(until, Number(r.gracePeriodExpiresDate) || 0);
        else if (last.status !== 1) until = Math.min(until, Number(t.revocationDate) || until, Date.now());
        if (!Number.isFinite(until)) continue;
        if (best && best.until >= until) continue;
        best = {
          reference: String(t.originalTransactionId),
          product: String(t.productId),
          until,
          autoRenew: r.autoRenewStatus === 1,
          test: body.environment !== "Production",
          account: uuid(t.appAccountToken),
        };
      }
    }
    if (best) return best;
    break;
  }
  throw new Refused(400, "invalid_purchase");
}

// Google Play Developer API, purchases.subscriptionsv2.get.
async function askGoogle(purchaseToken: string, deps: Deps): Promise<StoreAnswer> {
  if (!deps.googleServiceAccount) throw new Refused(503, "not_configured");
  const sa = JSON.parse(deps.googleServiceAccount) as { client_email: string; private_key: string };
  const iat = Math.floor(Date.now() / 1000);
  const assertion = await signJwt("RS256", sa.private_key, {}, {
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/androidpublisher",
    aud: "https://oauth2.googleapis.com/token",
    iat,
    exp: iat + 300,
  });
  const auth = await deps.fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
    signal: timeout(),
  });
  const { access_token } = await auth.json().catch(() => ({})) as { access_token?: string };
  if (!auth.ok || !access_token) {
    console.error("premium-verify: Google sign-in", auth.status);
    throw new Refused(502, "store_unavailable");
  }
  const res = await deps.fetch(
    `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${APP_ID}` +
      `/purchases/subscriptionsv2/tokens/${encodeURIComponent(purchaseToken)}`,
    { headers: { authorization: `Bearer ${access_token}` }, signal: timeout() },
  );
  if ([400, 404, 410].includes(res.status)) {
    await res.body?.cancel();
    throw new Refused(400, "invalid_purchase");
  }
  if (!res.ok) {
    await res.body?.cancel();
    console.error("premium-verify: Google", res.status);
    throw new Refused(502, "store_unavailable");
  }
  const s = await res.json() as {
    subscriptionState?: string;
    lineItems?: {
      productId?: string;
      expiryTime?: string;
      autoRenewingPlan?: { autoRenewEnabled?: boolean };
    }[];
    externalAccountIdentifiers?: { obfuscatedExternalAccountId?: string };
    testPurchase?: unknown;
  };
  const state = (s.subscriptionState ?? "").replace("SUBSCRIPTION_STATE_", "");
  // Paid at a shop counter or by slow transfer: nothing to record yet.
  if (state === "PENDING") throw new Refused(409, "pending");
  const item = (s.lineItems ?? []).find((i) => PRODUCTS.includes(i.productId ?? ""));
  const expiry = Date.parse(item?.expiryTime ?? "");
  if (!item || !Number.isFinite(expiry)) throw new Refused(400, "invalid_purchase");
  // CANCELED only means that it will not renew: paid until the expiry time.
  const paid = ["ACTIVE", "IN_GRACE_PERIOD", "CANCELED"].includes(state);
  return {
    reference: purchaseToken,
    product: item.productId!,
    until: paid ? expiry : Math.min(expiry, Date.now()),
    autoRenew: item.autoRenewingPlan?.autoRenewEnabled === true,
    test: s.testPurchase !== undefined,
    account: uuid(s.externalAccountIdentifiers?.obfuscatedExternalAccountId),
  };
}

export async function handle(req: Request, deps: Deps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const authorization = req.headers.get("authorization") ?? "";
  if (!/^Bearer \S+$/i.test(authorization)) return json(401, { error: "unauthorized" });

  const rpc = async (name: string, args: Record<string, unknown>) => {
    const res = await deps.fetch(`${deps.supabaseUrl}/rest/v1/rpc/${name}`, {
      method: "POST",
      headers: {
        authorization: `Bearer ${deps.supabaseKey}`,
        apikey: deps.supabaseKey,
        "content-type": "application/json",
      },
      body: JSON.stringify(args),
      signal: timeout(),
    });
    if (!res.ok) {
      await res.body?.cancel();
      console.error("premium-verify: database", name, res.status);
      throw new Refused(502, "unavailable");
    }
    return await res.json();
  };

  try {
    const userRes = await deps.fetch(`${deps.supabaseUrl}/auth/v1/user`, {
      headers: { authorization, apikey: deps.supabaseKey },
      signal: timeout(),
    });
    if (!userRes.ok) {
      await userRes.body?.cancel();
      return json(userRes.status >= 500 ? 502 : 401, { error: "unauthorized" });
    }
    const user = await userRes.json() as { id?: string; is_anonymous?: boolean };
    if (!uuid(user.id) || user.is_anonymous) return json(401, { error: "unauthorized" });

    const body = await req.json().catch(() => null) as
      | { provider?: unknown; reference?: unknown; refresh?: unknown }
      | null;
    let provider = body?.provider, reference = body?.reference;
    if (body?.refresh === true) {
      const own = await rpc("admin_subscription_ref", { p_user: user.id }) as
        | { provider: Provider; reference: string }
        | null;
      if (!own) return json(200, { premium: false });
      ({ provider, reference } = own);
    }
    if (typeof reference !== "string" || reference.length === 0 || reference.length > 2048) {
      return json(400, { error: "invalid_purchase" });
    }
    let answer: StoreAnswer;
    if (provider === "app_store") answer = await askApple(reference, deps);
    else if (provider === "play_store") answer = await askGoogle(reference, deps);
    else return json(400, { error: "invalid_purchase" });

    const result = await rpc("admin_apply_subscription", {
      p_user: user.id,
      p_provider: provider,
      p_ref: answer.reference,
      p_product: answer.product,
      p_until: new Date(answer.until).toISOString(),
      p_auto_renew: answer.autoRenew,
      p_test: answer.test,
      p_account: answer.account,
    });
    if (result === "linked_elsewhere") return json(409, { error: "linked_elsewhere" });
    return json(200, { premium: result === "kept_other" || answer.until > Date.now() });
  } catch (e) {
    if (e instanceof Refused) return json(e.status, { error: e.code });
    // Name only: messages could contain purchase details.
    console.error("premium-verify: error", e instanceof Error ? e.name : "unknown");
    return json(502, { error: "unavailable" });
  }
}
