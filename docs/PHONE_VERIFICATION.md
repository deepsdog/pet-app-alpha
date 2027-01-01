# Verifikasi nomor HP (pencarian teman lewat nomor telepon)

Status: kode siap, **belum aktif**. Selama `whatsapp_receiver_number` = 0 aplikasi
menyembunyikan fitur ini. Pak D memilih cara gratis ini pada 2026-12-29.

## Cara kerja
1. Teman > "Nomor HP saya" > **Verifikasi**. `start_phone_claim` membuat kode sekali pakai
   (15 menit) yang terikat pada akun yang sedang masuk.
2. Tombol **Verifikasi lewat WhatsApp** membuka WhatsApp dengan pesan yang sudah terisi.
   Pengguna menekan Kirim.
3. Meta meneruskan pesan ke Edge Function `whatsapp-inbound`, yang memeriksa tanda tangan
   Meta lalu memanggil `receive_phone_claim`. Nomor **pengirim** disimpan sebagai nomor
   terverifikasi akun itu.
4. Aplikasi memeriksa `my_phone_state` setiap 3 detik dan menampilkan hasilnya.
5. Teman menemukan pengguna itu hanya bila "Teman bisa menemukan saya" menyala.

Kumpaw **tidak pernah membalas**. Meta hanya menagih pesan dari bisnis ke pengguna; sejak
1 Oktober 2026 balasan biasa pun berbayar
([harga Meta](https://developers.facebook.com/documentation/business-messaging/whatsapp/pricing/non-template-messages/)).

## Pengamanan
- Isi pesan harus sama persis (spasi dan huruf besar/kecil diabaikan). Teksnya menyebut "akun
  Kumpaw SAYA SENDIRI" dan melarang mengirim pesan dari orang lain, sehingga kode tidak bisa
  disamarkan sebagai pesan lain. Sisa risiko: orang yang tetap mengirim teks itu atas
  permintaan penipu. Nomornya tidak terlihat oleh penipu selain bentuk tersamar.
- Bukti terbaru menang: bila nomor yang sama diverifikasi di akun lain, akun lama kehilangan
  nomor itu. Pemilik asli selalu bisa mengambil kembali nomornya.
- Pengguna WhatsApp dengan username: Meta dapat menghilangkan nomor dari webhook
  ([dokumen Meta](https://developers.facebook.com/documentation/business-messaging/whatsapp/business-scoped-user-ids/)).
  Aplikasi menjelaskan bahwa username perlu dihapus sementara.
- Isi pesan, kode, dan nomor tidak dicatat di log.
- Nomor penerima dipakai bersama Legaline (aplikasi lain milik Pak D). Pesan berisi kode
  `LGL-` + 10 karakter heksadesimal dibuang sebelum menyentuh database: tidak dibalas, tidak
  dicatat, dan tidak diteruskan. Penerusan ke Legaline belum dibuat dan perlu persetujuan
  Pak D (menunggu perjanjian pemrosesan data antara kedua PT).

## Mengaktifkan
1. Nomor khusus Kumpaw didaftarkan di akun WhatsApp Business terpisah (Meta business
   590494398473331), bukan di akun QODE.
2. Secret Edge Function (dipasang Pak D): `WHATSAPP_APP_SECRET` (App secret aplikasi "Kumpaw
   Verifikasi") dan `WHATSAPP_WEBHOOK_VERIFY_TOKEN` (teks acak, minimal 16 karakter).
3. Meta > aplikasi > WhatsApp > Configuration: Callback URL
   `https://betqztaxtkyzuxjurljy.supabase.co/functions/v1/whatsapp-inbound`, verify token yang
   sama, langganan field **messages**. Hubungkan aplikasi ke akun WhatsApp Kumpaw
   (`POST /{WABA_ID}/subscribed_apps`).
4. Terbitkan (Publish) aplikasi Meta. Menurut sumber pihak ketiga, aplikasi yang belum
   terbit hanya menerima webhook uji; pastikan di dashboard.
5. `update private.settings set value = 628xxxxxxxxxx where key = 'whatsapp_receiver_number';`
6. Uji dulu dengan `phone_verification_enabled` = 2 (hanya `private.admins`), lalu 1 untuk
   semua pengguna setelah persetujuan Pak D. Mematikan: 0.
7. Uji dengan dua akun: verifikasi, cari lewat nomor, sambungkan kontak, hapus nomor.

Di Supabase Auth, **Enable phone confirmations harus tetap menyala**. Bila mati, siapa pun
dapat memasang nomor siapa pun di akunnya.

## Batas (private.settings)
| Kunci | Awal |
|---|---|
| phone_claim_minutes | 15 |
| max_phone_claims_per_day (kode per akun) | 20 |
| max_phone_codes_per_number_per_day (verifikasi per nomor) | 5 |

## Cara lama (berbayar, mati)
Migration 026 dan Edge Function `send-otp` mengirim kode dari Kumpaw lewat template WhatsApp
`kumpaw_kode` (hook "Send SMS" Supabase Auth). Aplikasi tidak memakainya lagi dan
`phone_code_permit` menolak semua permintaan selama `phone_paid_codes_enabled` = 0.
Menyalakannya lagi perlu metode pembayaran di Meta dan persetujuan Pak D.
