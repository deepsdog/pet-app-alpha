// apple-revoke — ends Kumpaw's Sign in with Apple access when a user deletes
// their account (App Store guideline 5.1.1(v), Apple TN3194).
//
// The iOS app asks Apple for a fresh authorization code right before deleting
// the account and sends it here with the user's session. The code is exchanged
// for a token, checked against the user's own Apple identity and revoked.
// Nothing is stored: no Apple token is kept in the database.
//
// Deployed by .github/workflows/supabase-deploy.yml (--no-verify-jwt: the
// session is checked in handler.ts through Supabase Auth).
// Secrets: APPLE_TEAM_ID, APPLE_SIGNIN_KEY_ID, APPLE_SIGNIN_KEY_P8 (a key with
// "Sign in with Apple" enabled; NOT the App Store Connect API key).
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided automatically.
import { handle } from "./handler.ts";

const env = (name: string) => (Deno.env.get(name) ?? "").trim();

Deno.serve((req) =>
  handle(req, {
    supabaseUrl: env("SUPABASE_URL"),
    supabaseKey: env("SUPABASE_SERVICE_ROLE_KEY"),
    apple: {
      teamId: env("APPLE_TEAM_ID"),
      keyId: env("APPLE_SIGNIN_KEY_ID"),
      privateKey: env("APPLE_SIGNIN_KEY_P8"),
      clientId: "com.qodetech.kumpaw",
    },
    fetch,
  })
);
