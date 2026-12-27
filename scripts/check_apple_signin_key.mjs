// Memeriksa apakah Apple menerima key "Sign in with Apple" untuk apple-revoke.
// Mengirim kode otorisasi palsu: Apple menjawab invalid_grant bila key-nya
// benar (hanya kodenya yang salah) dan invalid_client bila key, Key ID, atau
// Team ID salah. Tidak ada data pengguna; key dan token tidak dicetak.
import { clientSecret } from "../supabase/functions/apple-revoke/handler.ts";

const env = (name) => (process.env[name] ?? "").trim();
const clientId = "com.qodetech.kumpaw";
let secret;
try {
  secret = await clientSecret({
    teamId: env("TEAM"),
    keyId: env("KEY_ID"),
    privateKey: env("P8"),
    clientId,
  });
} catch {
  console.log("::error::APPLE_SIGNIN_KEY_P8 bukan isi file .p8 yang valid. Tempel seluruh isi file, termasuk baris BEGIN dan END.");
  process.exit(1);
}
const res = await fetch("https://appleid.apple.com/auth/token", {
  method: "POST",
  headers: { "content-type": "application/x-www-form-urlencoded" },
  body: new URLSearchParams({
    client_id: clientId,
    client_secret: secret,
    grant_type: "authorization_code",
    code: "kumpaw-key-check",
  }),
  signal: AbortSignal.timeout(20_000),
}).catch(() => null);
if (res === null) {
  console.log("::warning::Key belum bisa dipastikan: server Apple tidak terjangkau.");
  process.exit(0);
}
const { error } = await res.json().catch(() => ({}));
if (error === "invalid_grant") {
  console.log("Key Sign in with Apple diterima Apple.");
} else if (error === "invalid_client") {
  console.log("::error::Apple menolak key (invalid_client). Pastikan key-nya punya Sign in with Apple untuk com.qodetech.kumpaw, dan APPLE_SIGNIN_KEY_ID berasal dari file .p8 yang sama.");
  process.exit(1);
} else {
  console.log(`::warning::Key belum bisa dipastikan: Apple menjawab HTTP ${res.status} ${error ?? ""}`);
}
