// Run: deno test supabase/functions/apple-revoke
import { clientSecret, type Deps, handle, pemToDer } from "./handler.ts";

function equal(actual: unknown, expected: unknown) {
  const [a, e] = [JSON.stringify(actual), JSON.stringify(expected)];
  if (a !== e) throw new Error(`expected ${e}, got ${a}`);
}

const pair = await crypto.subtle.generateKey(
  { name: "ECDSA", namedCurve: "P-256" },
  true,
  ["sign", "verify"],
);
const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
const body = btoa(String.fromCharCode(...der));
const pem = `-----BEGIN PRIVATE KEY-----\n${body.match(/.{1,64}/g)!.join("\n")}\n-----END PRIVATE KEY-----\n`;
const apple = {
  teamId: "TEAM123456",
  keyId: "KEY1234567",
  privateKey: pem,
  clientId: "com.qodetech.kumpaw",
};
const idToken = (sub: string) => `h.${btoa(JSON.stringify({ sub })).replace(/=+$/, "")}.s`;

type Call = { url: string; form: URLSearchParams; headers: Headers };

function setup(over: {
  userStatus?: number;
  identities?: unknown[];
  tokenStatus?: number;
  sub?: string;
  revokeStatus?: number;
  apple?: typeof apple;
  down?: boolean;
} = {}) {
  const calls: Call[] = [];
  const deps: Deps = {
    supabaseUrl: "https://db.example",
    supabaseKey: "server-key",
    apple: over.apple ?? apple,
    fetch: ((url: string, init: RequestInit = {}) => {
      calls.push({
        url,
        form: new URLSearchParams(init.body?.toString() ?? ""),
        headers: new Headers(init.headers),
      });
      if (url.endsWith("/auth/v1/user")) {
        return Promise.resolve(Response.json(
          { identities: over.identities ?? [{ provider: "apple", identity_data: { sub: "apple-1" } }] },
          { status: over.userStatus ?? 200 },
        ));
      }
      if (over.down) return Promise.reject(new TypeError("network"));
      if (url.endsWith("/auth/token")) {
        const status = over.tokenStatus ?? 200;
        return Promise.resolve(Response.json(
          status === 200
            ? { refresh_token: "refresh-1", id_token: idToken(over.sub ?? "apple-1") }
            : { error: "invalid_grant" },
          { status },
        ));
      }
      const status = over.revokeStatus ?? 200;
      return Promise.resolve(
        status === 200 ? new Response(null) : Response.json({ error: "invalid_client" }, { status }),
      );
    }) as typeof fetch,
  };
  return { calls, deps };
}

const request = (code: unknown = "code-1", auth: string | null = "Bearer session") =>
  new Request("https://fn.example", {
    method: "POST",
    headers: auth ? { authorization: auth } : {},
    body: JSON.stringify({ code }),
  });

async function result(res: Response) {
  return [res.status, await res.json()];
}

Deno.test("exchanges the code, then revokes the refresh token", async () => {
  const { calls, deps } = setup();
  equal(await result(await handle(request(), deps)), [200, { revoked: true }]);
  equal(calls.map((c) => c.url), [
    "https://db.example/auth/v1/user",
    "https://appleid.apple.com/auth/token",
    "https://appleid.apple.com/auth/revoke",
  ]);
  equal(calls[0].headers.get("authorization"), "Bearer session");
  equal(calls[1].form.get("code"), "code-1");
  equal(calls[1].form.get("grant_type"), "authorization_code");
  equal(calls[2].form.get("token"), "refresh-1");
  equal(calls[2].form.get("token_type_hint"), "refresh_token");
  equal(calls[2].form.get("client_id"), "com.qodetech.kumpaw");
});

Deno.test("another Apple account is never revoked", async () => {
  const { calls, deps } = setup({ sub: "someone-else" });
  equal(await result(await handle(request(), deps)), [409, { error: "apple_account_mismatch" }]);
  equal(calls.some((c) => c.url.endsWith("/auth/revoke")), false);
});

Deno.test("no session, bad session, no Apple login, bad code: Apple is not called", async () => {
  const cases: [Request, Parameters<typeof setup>[0], number][] = [
    [request("code-1", null), {}, 401],
    [request(), { userStatus: 403 }, 401],
    [request(), { identities: [{ provider: "google", id: "g" }] }, 400],
    [request(""), {}, 400],
    [request(5), {}, 400],
    [request("x".repeat(2049)), {}, 400],
    [new Request("https://fn.example"), {}, 405],
    [request(), { apple: { ...apple, privateKey: "" } }, 503],
  ];
  for (const [req, over, status] of cases) {
    const { calls, deps } = setup(over);
    const res = await handle(req, deps);
    await res.body?.cancel();
    equal(res.status, status);
    equal(calls.some((c) => c.url.includes("apple.com")), false);
  }
});

Deno.test("Apple errors are reported, not shown as success", async () => {
  equal(await result(await handle(request(), setup({ tokenStatus: 400 }).deps)), [502, { error: "apple_token_failed" }]);
  equal(await result(await handle(request(), setup({ revokeStatus: 400 }).deps)), [502, { error: "apple_revoke_failed" }]);
  equal(await result(await handle(request(), setup({ down: true }).deps)), [502, { error: "unavailable" }]);
});

Deno.test("client secret is a valid ES256 token with Apple's claims", async () => {
  const [h, p, s] = (await clientSecret(apple, 1_800_000_000_000)).split(".");
  const dec = (v: string) => atob(v.replace(/-/g, "+").replace(/_/g, "/"));
  equal(JSON.parse(dec(h)), { alg: "ES256", kid: "KEY1234567" });
  equal(JSON.parse(dec(p)), {
    iss: "TEAM123456",
    iat: 1_800_000_000,
    exp: 1_800_000_300,
    aud: "https://appleid.apple.com",
    sub: "com.qodetech.kumpaw",
  });
  const ok = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    pair.publicKey,
    Uint8Array.from(dec(s), (c) => c.charCodeAt(0)),
    new TextEncoder().encode(`${h}.${p}`),
  );
  equal(ok, true);
});

Deno.test("key text is accepted in the shapes people paste", () => {
  for (const text of [pem, pem.replace(/\n/g, "\r\n"), pem.replace(/\n/g, " "), pem.replace(/\n/g, "\\n"), body, btoa(pem)]) {
    equal([...pemToDer(text)], [...der]);
  }
});
