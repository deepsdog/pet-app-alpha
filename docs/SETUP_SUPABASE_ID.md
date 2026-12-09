# Panduan setup server Kumpaw (Supabase) — untuk pemilik produk

Waktu: sekitar 20 menit. Tidak perlu kemampuan pemrograman. Paket gratis Supabase cukup untuk alpha tertutup.

## Yang TIDAK boleh dikirim ke siapa pun (termasuk Claude)
- Database password (dibuat di langkah 1).
- **Secret key** (`sb_secret_...`) atau kunci lama `service_role`.
- Kode OTP atau password akun Supabase/GitHub Bapak.

Yang **boleh** dibagikan: **Project URL** dan **Publishable key** (`sb_publishable_...`). Keduanya memang dirancang untuk ditanam di aplikasi, dan keamanannya dijaga oleh aturan database (RLS) yang sudah kami uji.

## Langkah 1 — Buat project
1. Buka https://supabase.com, masuk (bisa dengan akun GitHub).
2. **New project**. Nama: `kumpaw-dev`. Region: **Southeast Asia (Singapore)**. Plan: **Free**.
3. Buat Database password yang kuat, simpan sendiri (misalnya di password manager). Tunggu sekitar 2 menit hingga project siap.

## Langkah 2 — Pasang struktur database
1. Menu kiri **SQL Editor** → **New query**.
2. Buka file `supabase/setup_all.sql` di repositori GitHub `deepsdog/pet-app-alpha`, tekan tombol **Copy raw file**.
3. Tempel ke SQL Editor, tekan **Run** satu kali. Hasil yang diharapkan: "Success. No rows returned". Jika muncul peringatan "destructive operation", pilih jalankan (ini project baru yang masih kosong).
4. Jangan jalankan dua kali. Jika ada pesan error merah, salin teks error-nya ke Claude (teks error tidak berisi rahasia).

## Langkah 3 — Pengaturan login
Menu **Authentication**:
1. **Sign In / Providers**: pastikan **Email** aktif; **Allow anonymous sign-ins** = OFF; **Confirm email** = ON.
2. Pengaturan password (di bagian Email atau Attack Protection): minimum length **10**.
3. **Attack Protection** → CAPTCHA: boleh dilewati dulu untuk alpha tertutup; wajib sebelum beta publik.

## Langkah 4 — Ambil dua nilai publik
Menu **Project Settings** → **API Keys** (dan **Data API** untuk URL):
- **Project URL**, bentuknya `https://xxxx.supabase.co`
- **Publishable key**, diawali `sb_publishable_`

## Langkah 5 — Serahkan ke build otomatis (pilih salah satu)
**A. Paling aman dan rapi:** GitHub → repositori `deepsdog/pet-app-alpha` → **Settings** → **Secrets and variables** → **Actions** → **New repository secret**:
- Name `SUPABASE_URL`, value = Project URL
- Name `SUPABASE_KEY`, value = Publishable key

Lalu kabari Claude "sudah". Build APK berikutnya otomatis memakai server sungguhan.

**B. Lebih mudah:** kirim Project URL dan Publishable key di thread. Ini dapat diterima karena keduanya kunci publik. Jangan pernah mengirim Secret key atau Database password.

## Setelah itu
- Claude memicu build APK mode terhubung dan mengirim link unduhannya.
- Uji dengan dua akun (dua email berbeda). Selama alpha, lokasi hanya tampil bila minimal 3 pengguna berbagi area (perlindungan privasi). Untuk uji dua orang, Claude dapat memberi satu perintah SQL agar batas sementara menjadi 1 di project dev saja.
- Project gratis Supabase dijeda otomatis jika tidak dipakai sekitar 1 minggu; cukup tekan **Restore** di dashboard.
