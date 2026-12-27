# Panduan login Google, Facebook, dan Apple — Kumpaw

Kode aplikasi (APK dan web) sudah siap. Tombol tiap penyedia baru muncul setelah penyedia itu diaktifkan di Supabase dan Claude menyalakannya di build. Dengan begitu pengguna tidak pernah melihat tombol yang belum berfungsi.

## Aturan keamanan
- **Client Secret, App Secret, dan file kunci Apple (.p8) diisi sendiri oleh Bapak** langsung di dashboard Supabase. Jangan dikirim lewat chat, termasuk kepada Claude.
- Client ID dan App ID boleh dibagikan karena bukan rahasia.

## Nilai yang dipakai di semua penyedia
- **Callback URL** (diminta Google, Meta, dan Apple): `https://betqztaxtkyzuxjurljy.supabase.co/auth/v1/callback`
- Di Supabase → Authentication → **URL Configuration** → Redirect URLs, tambahkan:
  - `com.qodetech.kumpaw://login-callback` (untuk APK)
  - setiap alamat web Kumpaw: `https://kumpaw.id/**`, `https://www.kumpaw.id/**`, dan `https://kumpaw.pages.dev/**` (alamat lama, tetap dipakai aplikasi dan halaman toko)

## 1. Google (gratis, ±20 menit)
1. https://console.cloud.google.com → buat project `Kumpaw`.
2. **Google Auth Platform / OAuth consent screen**: tipe *External*, nama aplikasi Kumpaw, email dukungan, tautan kebijakan privasi (boleh menyusul untuk mode Testing). Selama status *Testing*, hanya email yang Bapak daftarkan sebagai *test users* yang bisa login.
3. **Clients → Create client** → tipe **Web application** → Authorized redirect URI = Callback URL di atas.
4. Salin **Client ID** dan **Client Secret** → Supabase → Authentication → **Sign In / Providers → Google** → aktifkan, tempel, Save.

## 2. Facebook (gratis, ±30 menit)
1. https://developers.facebook.com → My Apps → **Create App** → use case *Authenticate and request data from users with Facebook Login*.
2. Facebook Login → Settings → **Valid OAuth Redirect URIs** = Callback URL. Pastikan izin `email` aktif.
3. App settings → Basic: salin **App ID** dan **App Secret**; isi Privacy Policy URL dan *User data deletion* URL (dari paket kebijakan).
4. Supabase → Sign In / Providers → **Facebook** → aktifkan, tempel, Save.
5. Selama mode *Development*, hanya akun yang diberi peran di aplikasi Meta yang bisa login. Untuk publik: ubah ke *Live* (butuh kebijakan privasi; verifikasi bisnis mungkin diminta).

## 3. Apple (BERBAYAR — perlu persetujuan Bapak)
- Membutuhkan **Apple Developer Program, USD 99 per tahun**. Untuk aplikasi iOS di App Store yang menawarkan login Google/Facebook, Apple pada umumnya juga mewajibkan *Sign in with Apple* (atau alternatif setara).
- Langkah setelah terdaftar: buat **App ID** `com.qodetech.kumpaw` dengan Sign in with Apple, **Services ID** (Return URL = Callback URL), dan **Key** (.p8). Supabase memerlukan *secret* yang dibuat dari kunci tersebut; **secret ini kedaluwarsa tiap 6 bulan** dan harus diperbarui.
- Di Android dan web, login Apple berjalan lewat halaman web Apple.

## Setelah penyedia aktif
Kabari Claude penyedia mana yang sudah aktif (misalnya "Google dan Facebook sudah"). Claude menyalakan tombolnya (`OAUTH_PROVIDERS`), membangun ulang APK dan paket web, lalu mengirim tautannya.

## Catatan teknis
- Akun dengan email yang sama (misalnya daftar dengan password lalu masuk dengan Google) digabungkan otomatis oleh Supabase bila email sudah terverifikasi.
- Pengguna login sosial tetap tunduk pada aturan privasi yang sama (default tidak terlihat, lokasi kasar).
