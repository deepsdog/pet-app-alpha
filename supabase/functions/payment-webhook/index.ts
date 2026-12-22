// payment-webhook — receives DOKU payment notifications (migration 025).
// Answers 501 until the DOKU_* secrets are set. Setup: docs/PAYMENTS.md.
// Deploy: supabase functions deploy payment-webhook --no-verify-jwt
// (DOKU cannot send a Supabase JWT; the DOKU signature is checked instead.)
import { createClient } from "jsr:@supabase/supabase-js@2";
import { dokuConfig } from "../_shared/doku.ts";
import { handleNotification } from "./handler.ts";

Deno.serve((req) =>
  handleNotification(req, dokuConfig((k) => Deno.env.get(k)), "/functions/v1/payment-webhook", async (p) => {
    const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false },
    });
    const { data, error } = await db.rpc("apply_payment", p);
    if (error) throw new Error(error.message);
    return data as string;
  })
);
