// payment-checkout — opens a DOKU Checkout page for a Pro bill, or for the
// administrator's test payment, and re-checks a pending one (migration 049).
// Answers 501 until the DOKU_* secrets are set. Setup: docs/PAYMENTS.md.
// Deployed by .github/workflows/supabase-deploy.yml.
import { dokuConfig } from "../_shared/doku.ts";
import { rpcClient } from "../_shared/rpc.ts";
import { handleCheckout } from "./handler.ts";

const env = (k: string) => Deno.env.get(k) ?? "";

Deno.serve((req) => {
  const url = env("SUPABASE_URL"), service = env("SUPABASE_SERVICE_ROLE_KEY");
  return handleCheckout(req, {
    config: dokuConfig((k) => Deno.env.get(k)),
    asUser: rpcClient(url, env("SUPABASE_ANON_KEY"), req.headers.get("Authorization") ?? ""),
    asService: rpcClient(url, service, `Bearer ${service}`),
    urls: { back: "https://kumpaw.id/", notify: `${url}/functions/v1/payment-webhook` },
  });
});
