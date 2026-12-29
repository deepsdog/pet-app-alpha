# Verifikasi nomor HP (pencarian teman lewat nomor telepon)

Status: kode siap, **belum aktif**. Selama `phone_verification_enabled` = 0 aplikasi
menyembunyikan fitur ini dan server menolak mengirim kode, jadi tidak ada biaya.

## Cara kerja
1. Teman & Chat > "Nomor HP saya" > **Verifikasi**. Aplikasi memanggil `auth.updateUser(phone)`.
2. Supabase Auth membuat kode dan memanggil hook Edge Function `send-otp`.
3. `send-otp` meminta izin ke `phone_code_permit` (saklar, batas, plafon biaya), lalu
   mengirim kode lewat WhatsApp Cloud API (Meta).
4. Pengguna mengetik kode, `verifyOTP(phoneChange)` menandai nomor sebagai terverifikasi.
5. Teman menemukan pengguna itu hanya bila "Teman bisa menemukan saya" menyala.

Daftar akun atau masuk memakai nomor HP tetap ditolak oleh `send-otp`.

## Mengaktifkan (perlu persetujuan Pak D karena berbiaya)
1. Meta: aplikasi dengan produk WhatsApp, nomor pengirim, dan metode pembayaran. Untuk uji
   gratis cukup nomor uji Meta (maks. 5 penerima terdaftar).
2. Buat template kategori **Authentication**, nama `kumpaw_kode`, bahasa `id`, tombol
   "copy code", kedaluwarsa 5 menit. Tunggu disetujui.
3. Gabungkan migration 026 ke `main` (dijalankan oleh workflow Supabase).
4. Fungsi `send-otp` ikut di-deploy oleh workflow yang sama (tanpa JWT; keamanannya dari
   tanda tangan hook).
5. Dashboard > Authentication > Hooks: aktifkan **Send SMS** ke
   `https://betqztaxtkyzuxjurljy.supabase.co/functions/v1/send-otp`, buat secret-nya.
6. Secret Edge Function: `SEND_SMS_HOOK_SECRET`, `WHATSAPP_TOKEN` (token system user
   permanen), `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_API_VERSION`. Opsional:
   `WHATSAPP_ACCOUNT_ID` (ID akun WhatsApp Business pengirim), diperlukan bila token
   menjangkau lebih dari satu akun. Penolakan Meta dicatat di log fungsi (kode, subcode,
   trace), tanpa nomor maupun kode.
7. Dashboard > Authentication > Sign In / Providers > Phone: aktifkan, **Enable phone
   confirmations tetap menyala** (bila mati, nomor siapa pun dianggap terverifikasi tanpa
   kode), panjang kode 6, masa berlaku 300 detik.
8. Kebijakan Privasi (ID + EN): tambahkan teks di bawah, naikkan versi, jalankan
   `python3 tool/build_legal.py`.
9. Terakhir: `update private.settings set value = 1 where key = 'phone_verification_enabled';`
   Mematikan lagi: nilai 0. Mode uji: nilai 2, hanya untuk akun di `private.admins`.
10. Uji dengan dua akun: verifikasi, cari lewat nomor, sambungkan kontak, hapus nomor.

## Teks kebijakan privasi
- Data: "**Nomor HP Anda.** Hanya jika Anda memverifikasinya. Nomor disimpan di akun Anda,
  tidak ditampilkan kepada pengguna lain, dan dipakai agar teman yang menyimpan nomor Anda
  dapat menemukan Anda bila Anda mengizinkannya. Untuk mencegah penyalahgunaan, sandi (hash)
  nomor yang meminta kode dicatat, dan catatan yang lebih lama dari 48 jam dihapus saat
  permintaan kode berikutnya. Nomor dapat dihapus kapan saja di Teman & Chat."
- Prosesor: "Meta Platforms (WhatsApp), untuk mengirim kode verifikasi ke nomor yang Anda masukkan."

## Batas (private.settings)
| Kunci | Awal |
|---|---|
| max_phone_codes_per_day (per akun) | 5 |
| max_phone_codes_per_number_per_day | 5 |
| max_phone_codes_total_per_day (plafon biaya) | 200 |

Permintaan yang diizinkan tetap dihitung walaupun WhatsApp gagal mengirim.
