// payment-webhook — receives DOKU payment notifications (migration 049).
// Answers 501 until the DOKU_* secrets are set. Setup: docs/PAYMENTS.md.
// Deployed by .github/workflows/supabase-deploy.yml with --no-verify-jwt:
// DOKU cannot send a Supabase session; its signature is checked instead.
import { dokuConfig } from "../_shared/doku.ts";
import { rpcClient } from "../_shared/rpc.ts";
import { type Apply, handleNotification } from "./handler.ts";

const env = (k: string) => Deno.env.get(k) ?? "";

Deno.serve((req) => {
  const service = env("SUPABASE_SERVICE_ROLE_KEY");
  const db = rpcClient(env("SUPABASE_URL"), service, `Bearer ${service}`);
  return handleNotification(
    req,
    dokuConfig((k) => Deno.env.get(k)),
    "/functions/v1/payment-webhook",
    ((p) => db("apply_online_payment", p)) as Apply,
  );
});
