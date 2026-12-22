// payment-checkout — opens a DOKU Checkout page for a booking or a featured
// listing, and re-checks a pending payment (migration 025).
// Answers 501 until the DOKU_* secrets are set. Setup: docs/PAYMENTS.md.
// Deploy: supabase functions deploy payment-checkout
import { createClient, type SupabaseClient } from "jsr:@supabase/supabase-js@2";
import { dokuConfig } from "../_shared/doku.ts";
import { handleCheckout } from "./handler.ts";

const rpc = (db: SupabaseClient) => async (name: string, params: Record<string, unknown>) => {
  const { data, error } = await db.rpc(name, params);
  if (error) throw new Error(error.message);
  return data;
};

Deno.serve((req) => {
  const url = Deno.env.get("SUPABASE_URL")!;
  const options = { auth: { persistSession: false } };
  const user = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    ...options,
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
  });
  const service = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, options);
  return handleCheckout(req, {
    config: dokuConfig((k) => Deno.env.get(k)),
    asUser: rpc(user),
    ownsOrder: async (id) => {
      const { data } = await user.from("payment_orders").select("id").eq("id", id).maybeSingle();
      return data !== null;
    },
    asService: rpc(service),
    urls: {
      back: Deno.env.get("PAYMENT_RETURN_URL") ?? "https://kumpaw.pages.dev/",
      notify: `${url}/functions/v1/payment-webhook`,
    },
  });
});
