// Logic of the apple-revoke Edge Function, separate from index.ts so it can be
// tested without a server (handler.test.ts).

export type AppleConfig = {
  teamId: string;
  keyId: string;
  privateKey: string; // text of the "Sign in with Apple" AuthKey_XXXX.p8 file
  clientId: string; // bundle ID for the native iOS sheet
};

export type Deps = {
  supabaseUrl: string;
  supabaseKey: string;
  apple: AppleConfig;
  fetch: typeof fetch;
};

const APPLE = "https://appleid.apple.com";

function json(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

function b64url(data: Uint8Array | string): string {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : data;
  return btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** Accepts the .p8 text also when it was pasted on one line or base64-encoded. */
export function pemToDer(text: string): Uint8Array<ArrayBuffer> {
  let raw = text.trim();
  if (!raw.includes("BEGIN")) {
    try {
      const dec = atob(raw.replace(/\s/g, ""));
      if (dec.includes("BEGIN")) raw = dec;
    } catch {
      // Not base64 of a PEM file: handled as a bare key body below.
    }
  }
  const body = raw.replace(/-----[^-]+-----/g, "").replace(/\\n|[^A-Za-z0-9+/=]/g, "");
  return Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
}

/** Short-lived ES256 client secret Apple requires for its token endpoints. */
export async function clientSecret(cfg: AppleConfig, now = Date.now()): Promise<string> {
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(cfg.privateKey),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const iat = Math.floor(now / 1000);
  const input = b64url(JSON.stringify({ alg: "ES256", kid: cfg.keyId })) + "." +
    b64url(JSON.stringify({
      iss: cfg.teamId,
      iat,
      exp: iat + 300,
      aud: APPLE,
      sub: cfg.clientId,
    }));
  const sig = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(input),
  );
  return `${input}.${b64url(new Uint8Array(sig))}`;
}

/** `sub` of an ID token received directly from Apple over TLS. */
function subject(idToken: unknown): string | null {
  try {
    const part = String(idToken).split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    const sub = JSON.parse(atob(part)).sub;
    return typeof sub === "string" ? sub : null;
  } catch {
    return null;
  }
}

type Identity = { provider?: string; id?: string; identity_data?: { sub?: string } };

export async function handle(req: Request, deps: Deps): Promise<Response> {
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const authorization = req.headers.get("authorization") ?? "";
  if (!/^Bearer \S+$/i.test(authorization)) return json(401, { error: "unauthorized" });

  try {
    // 1. Who is calling? Supabase Auth validates the session token.
    const userRes = await deps.fetch(`${deps.supabaseUrl}/auth/v1/user`, {
      headers: { authorization, apikey: deps.supabaseKey },
      signal: AbortSignal.timeout(10_000),
    });
    if (!userRes.ok) {
      await userRes.body?.cancel();
      return json(userRes.status >= 500 ? 502 : 401, { error: "unauthorized" });
    }
    const user = await userRes.json() as { identities?: Identity[] };
    const appleIds = (user.identities ?? [])
      .filter((i) => i.provider === "apple")
      .map((i) => i.identity_data?.sub ?? i.id);
    if (appleIds.length === 0) return json(400, { error: "no_apple_identity" });

    const body = await req.json().catch(() => null) as { code?: unknown } | null;
    const code = body?.code;
    if (typeof code !== "string" || code.length === 0 || code.length > 2048) {
      return json(400, { error: "invalid_code" });
    }

    const { teamId, keyId, privateKey, clientId } = deps.apple;
    if (!teamId || !keyId || !privateKey || !clientId) {
      console.error("apple-revoke: Apple secrets are not set");
      return json(503, { error: "not_configured" });
    }
    const secret = await clientSecret(deps.apple);
    const post = (path: string, params: Record<string, string>) =>
      deps.fetch(`${APPLE}${path}`, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ client_id: clientId, client_secret: secret, ...params }),
        signal: AbortSignal.timeout(10_000),
      });

    // 2. Exchange the fresh authorization code for a token.
    const tokenRes = await post("/auth/token", { grant_type: "authorization_code", code });
    const token = await tokenRes.json().catch(() => ({})) as Record<string, unknown>;
    if (!tokenRes.ok || typeof token.refresh_token !== "string") {
      console.error("apple-revoke: token exchange failed", tokenRes.status, token.error);
      return json(502, { error: "apple_token_failed" });
    }

    // 3. Only revoke the Apple account that belongs to this Kumpaw account.
    const sub = subject(token.id_token);
    if (sub === null || !appleIds.includes(sub)) {
      return json(409, { error: "apple_account_mismatch" });
    }

    // 4. Revoke: ends the app's access under "Sign in with Apple".
    const revokeRes = await post("/auth/revoke", {
      token: token.refresh_token,
      token_type_hint: "refresh_token",
    });
    if (!revokeRes.ok) {
      const e = await revokeRes.json().catch(() => ({})) as Record<string, unknown>;
      console.error("apple-revoke: revoke failed", revokeRes.status, e.error);
      return json(502, { error: "apple_revoke_failed" });
    }
    await revokeRes.body?.cancel();
    return json(200, { revoked: true });
  } catch (e) {
    // Name only: messages could contain request details.
    console.error("apple-revoke: error", e instanceof Error ? e.name : "unknown");
    return json(502, { error: "unavailable" });
  }
}
