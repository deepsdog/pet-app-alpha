// premium-verify — asks Apple or Google whether a Premium subscription is paid
// and stores the answer (migration 041). The app never grants Premium itself.
//
// Deployed by .github/workflows/supabase-deploy.yml (--no-verify-jwt: the
// session is checked in handler.ts through Supabase Auth).
// Secrets, one set per store (docs/PREMIUM.md):
//   APPSTORE_IAP_ISSUER_ID, APPSTORE_IAP_KEY_ID, APPSTORE_IAP_KEY_P8
//   PLAY_SERVICE_ACCOUNT_JSON
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided automatically.
import { handle } from "./handler.ts";

const env = (name: string) => (Deno.env.get(name) ?? "").trim();

Deno.serve((req) =>
  handle(req, {
    supabaseUrl: env("SUPABASE_URL"),
    supabaseKey: env("SUPABASE_SERVICE_ROLE_KEY"),
    apple: {
      issuerId: env("APPSTORE_IAP_ISSUER_ID"),
      keyId: env("APPSTORE_IAP_KEY_ID"),
      privateKey: env("APPSTORE_IAP_KEY_P8"),
    },
    googleServiceAccount: env("PLAY_SERVICE_ACCOUNT_JSON"),
    fetch,
  })
);
