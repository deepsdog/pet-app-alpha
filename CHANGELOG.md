# Changelog

## Belum dirilis — bayar langganan Pro lewat DOKU (2026-12-31)
- Pak D (2026-12-31): "doku saya sudah daftar atas nama pt legalindo, integrasikan"; semua penjualan atas nama PT Legalindo (PT Platform Legalindo Nusantara).
- Web, tagihan Pro: tombol **Bayar online** membuka halaman DOKU; Pro aktif otomatis satu kali setelah DOKU melapor. Transfer bank tetap ada. Aplikasi Android dan iPhone tetap tanpa harga dan tagihan.
- Admin, Layanan > Langganan merchant: kartu **Pembayaran online DOKU** dengan pembayaran uji Rp10.000 dan daftar pembayaran yang perlu diperiksa.
- Halaman publik `paket-usaha.html` (paket, harga, refund, penjual, kontak) untuk pemeriksaan DOKU.
- Migration `049_doku_payments.sql` (`payments_mode`: 0 mati, 1 sandbox, 2 sungguhan hanya untuk uji admin, 3 dibuka untuk merchant), Edge Function `payment-checkout` dan `payment-webhook` (tertutup sampai secret `DOKU_*` diisi). Belum pernah diuji ke DOKU yang sebenarnya. Kebijakan v1.25. Panduan: `docs/PAYMENTS.md`.

## Rilis gabungan 1.0.1+48 (2027-01-01)
- Pak D (2027-01-01): "yes, lakukan rilis gabungan semuanya, lalu perbaharui web, apk dan ios app". Berisi PR #69, #70, #71, dan #73 (empat bagian di bawah).
- Nomor versi naik ke 1.0.1 karena Apple menolak unggahan baru bernomor 1.0.0 setelah versi itu disetujui.
- Kebijakan Privasi v1.24 berlaku sejak 1 Januari 2027; hanya akun baru yang diminta menyetujuinya.

## Belum dirilis — link profil untuk setiap pengguna, 1.0.1+48 (2026-12-29)
- Pak D (2026-12-29): "masing2 profile user, mempunyai link yang unik, agar setiap user lain yang mau add bisa langsung klik dan langsung menuju halaman profile user tersebut".
- Setiap pengguna punya link `kumpaw.id/u/<kode acak>` di profilnya sendiri: ketuk untuk menyalin, atau kirim lewat **Bagikan profil**.
- Yang membuka link langsung sampai di profil itu dengan nama, foto, dan tombol **Tambah teman**. Yang belum masuk akun masuk atau mendaftar dahulu, lalu profilnya terbuka. Isi profil tetap baru terbuka setelah permintaan diterima.
- **Ganti link** mematikan link lama. Pengguna yang diblokir tidak bisa memakai link.
- Migration `048_profile_links.sql` (juga di `setup_all.sql`; tidak bergantung pada 047). Kebijakan Privasi v1.24. Langkah agar link langsung membuka aplikasi: `docs/PROFILE_LINKS.md`.

## Belum dirilis — verifikasi nomor HP gratis lewat WhatsApp (2026-12-29)
- Pak D (2026-12-29): "hmmm gak ada verifikasi menggunakan wa saja yah atau layanan yang gratis/", lalu "iyah mau" untuk cara ini.
- Pengguna mengirim pesan berkode dari WhatsApp ke nomor Kumpaw, dan nomor pengirimnya menjadi nomor terverifikasi. Kumpaw tidak mengirim atau membalas pesan, jadi tidak ada biaya per pesan.
- Kode berlaku 15 menit, sekali pakai, dan terikat pada akun. Pesan yang diubah, nomor yang disembunyikan WhatsApp, dan nomor luar negeri ditolak dengan penjelasan di aplikasi.
- Migration `047_phone_by_whatsapp.sql` (juga di `setup_all.sql`), Edge Function `whatsapp-inbound`. Tersembunyi sampai nomor penerima dipasang (`docs/PHONE_VERIFICATION.md`). Kode berbayar (`send-otp`) dimatikan.
- Kebijakan Privasi v1.24 (bersama link profil).
- Baris di bawah komentar tidak lagi terpotong bila tanggalnya memuat tahun (komentar dari tahun sebelumnya).

## Belum dirilis — tampilan tablet dan web (2026-12-29)
- Pak D (2026-12-29): "Tampilan di tablet dan web, kurang ok, jadi kaya ngezoom gini ... Gak usah gede2 kaya gini."
- Di layar lebar setiap halaman tampil sebagai kolom di tengah (400 sampai 480, mengikuti tinggi layar), sehingga foto tidak lagi memenuhi layar. Menu pindah ke sisi kiri. Tampilan ponsel tegak tidak berubah.
- Sisi kosong di kiri dan kanan tetap bisa dipakai untuk menggulir (roda tetikus atau jari). Memutar tablet tidak mengubah tab atau isian.
- `lib/wide_layout.dart`; halaman baru ikut otomatis lewat transisi halaman. Tanpa migration.

## Belum dirilis — pintasan hapus unggahan dari feed (2026-12-31)
- Pak D (2026-12-31): "walaupun dari feed, harusnya ada shortcut untuk hapus".
- Di feed Anabul, unggahan milik sendiri kini punya menu **⋮** di pojok kanan atas kartu dengan **Hapus unggahan**. Pertanyaan konfirmasinya sama seperti di halaman unggahan; setelah dihapus kartunya langsung hilang dan muncul "Unggahan dihapus.". Unggahan orang lain tidak punya menu ini.
- Penghapusan memakai jalur yang sama (`delete_pet_post` + hapus file di penyimpanan, sisa dibersihkan `cleanup-post-media`). Tidak ada perubahan database.

## Belum dirilis — tambah teman dari Jelajah dan saran teman, 1.0.0+47 (2026-12-29)
- Pak D (2026-12-29): "kalau saya buka foto dari explorer, lalu saya klik user nya, saya harusnya bisa add mereka sebagai friend, di kolom friend juga tambahkan friend suggestion dengan meunjukan pet mereka atau pet favorit mereka".
- Profil yang masih tertutup kini menampilkan nama dan tombol **Tambah teman** bila orangnya punya unggahan publik. Profilnya baru terbuka setelah permintaan diterima.
- Halaman Teman: **Saran teman** dengan hewan mereka dan kecocokan dengan Anda. Tanpa izin hanya nama dan hewan di unggahan publik yang tampil; foto profil, hewan lain, dan hewan kesukaan hanya bila orangnya menyalakan "Tampilkan hewan saya di saran teman" (bawaan mati).
- Migration `046_friend_suggestions.sql` (juga di `setup_all.sql`). Kebijakan Privasi v1.22.

## Belum dirilis — semua pengguna bisa mengunggah foto apa saja, 1.0.0+46 (2026-12-29)
- Pak D (2026-12-29): "masih banyak yang gak bisa upload foto, hilangkan saja dulu restriction, semua user bisa upload foto apa saja"; tombol Terbitkan abu-abu di iPhone.
- Penyebab: tombol itu mati bagi pengguna yang belum menambahkan hewan (6 dari 11 akun). Menandai hewan kini tidak wajib; unggahan tanpa hewan menampilkan nama pemiliknya.
- Foto diperkecil oleh ponsel atau browser sebelum diolah, supaya foto besar tidak membuat halaman macet.
- Alasan laporan "Bukan hewan peliharaan" dihapus untuk unggahan. Pedoman Komunitas disesuaikan.
- Migration `045_posts_without_pet.sql` (also in `setup_all.sql`); pemeriksaan foto hewan (028) tetap mati.

## Belum dirilis — pesan galat kode WhatsApp (2026-12-28)
- Uji kode pertama ditolak Meta (kode 10, izin) dan aplikasi menampilkan "Akun tidak dapat diproses". Penyebab teks itu: Supabase Auth mengabaikan isi jawaban hook yang status HTTP-nya bukan 200. `send-otp` kini menjawab 200 dengan isi galat, sehingga "Kode tidak dapat dikirim" dan "Batas kode tercapai" sampai ke pengguna.
- Log `send-otp` mencatat subcode dan trace Meta; `WHATSAPP_ACCOUNT_ID` (opsional) menentukan akun pengirim.

## Belum dirilis — chat di pengumuman pet hilang, tanpa nomor telepon, 1.0.0+45 (2026-12-29)
- Pak D (2026-12-29): "untuk pilihan kontak jangan masukan nomor telpon, tapi kolom chat di halaman announcement tersebut saja, setiap user bisa upload foto dan sharing google loc".
- Setiap pengumuman pet hilang punya chat: pesan, foto, dan lokasi (titik di peta atau lokasi saat ini, dibuka di Google Maps). Semua pengguna yang masuk akun bisa membaca dan menulis selama pengumuman aktif.
- Nomor telepon dihilangkan dari formulir pengumuman, halaman pengumuman, teks bagikan, dan "Saya melihatnya". Nomor pada pengumuman lama tidak lagi dikirim server, juga ke aplikasi lama.
- Pengirim dan pemilik pet bisa menghapus pesan; pesan bisa dilaporkan (disembunyikan setelah 3 laporan) dan pengirimnya diblokir. Kata kasar ditolak.
- Pemilik dan semua yang ikut menulis mendapat notifikasi (jenis "Pet hilang").
- Migration `044_lost_pet_chat.sql` (juga di `setup_all.sql`), Edge Functions `cleanup-post-media`, `send-push`, `send-email`.
- Kebijakan Privasi v1.21.

## Belum dirilis — tab Pengumuman, pet hilang terlihat semua pengguna, 1.0.0+44 (2026-12-28)
- Pak D (2026-12-28): pengumuman anjing hilang tidak terlihat oleh pengguna lain; "sebaiknya ditambahkan tab di halaman utama"; "ketika masuk ada 2 pilihan lost pet announcement sama communities announcement".
- Penyebab: hanya teman dan orang yang lokasinya diketahui dalam 10 km yang melihat pengumuman. Kini semua pengguna yang masuk akun melihat semua pengumuman aktif; milik teman dan yang dalam 10 km tampil lebih dulu. Notifikasi tetap hanya untuk teman dan orang sekitar.
- Tab baru **Info** (halaman "Pengumuman") di samping Komunitas: **Pet hilang**, dan **Komunitas** untuk pengumuman dari komunitas yang diikuti.
- Migration `043_announcements_tab.sql` (juga di `setup_all.sql`): `lost_pets_near` diubah (aplikasi lama ikut menampilkan), `my_community_announcements` baru.
- Kebijakan Privasi v1.20.

## Belum dirilis — notifikasi di aplikasi, ponsel, dan email (2026-12-28)
- Pak D (2026-12-28): "kalau ada postingan baru dari teman kamu, komunitas atau announcement peliharaan hilang, kamu akan dapat notifikasi, kamu bisa pilih notif di app saja, hp atau email".
- **Kabar baru:** unggahan teman, pesan dan pengumuman komunitas, pet hilang (teman di mana pun, atau di sekitar area yang dibagikan di peta), laporan "Saya melihatnya", dan permintaan pertemanan. Lonceng di tab Anabul membuka daftarnya; tab kedua berisi Aktivitas yang sudah ada.
- **Pilihan per jenis** (Menu > Notifikasi): Di aplikasi, Ponsel, Email. Bawaan: aplikasi dan ponsel menyala, email mati. Pesan, Flash, permintaan pertemanan, dan komentar punya sakelar ponsel sendiri.
- **Email:** pet hilang langsung, kabar lain dalam satu ringkasan pukul 18.00 WIB dan hanya yang belum dibuka. Setiap email punya tautan berhenti.
- Pesan satu komunitas dihitung sebagai satu kabar sampai dibuka, paling banyak satu bunyi per 30 menit.
- Isi pesan, komentar, dan keterangan unggahan tidak pernah dikirim ke Google, Apple, atau Resend.
- Migration `042_notifications.sql` (also in `setup_all.sql`), Edge Functions `send-push` and `send-email`. Phone needs the Firebase and Apple setup, email needs the domain kumpaw.id verified at Resend: docs/NOTIFICATIONS.md. Until then the app says that they are not available yet.
- bootstrap.sh: Firebase manifest/plist settings, notification channel and icon, `aps-environment` entitlement (only once `FIREBASE_IOS_APP_ID` is filled; the App ID then needs Push Notifications enabled).
- Kebijakan Privasi v1.19.

## Belum dirilis — Kumpaw Premium, penjualan masih dimatikan (2026-12-28)
- Pak D (2026-12-28): "buat 29rb saja per bulan, kalau setahun gratis 2 bulan" dan "ok boleh melalui toko resmi dulu".
- Halaman Premium: Rp29.000 per bulan atau Rp290.000 per tahun, dengan pesan dukungan untuk Kumpaw dan komunitas pet Indonesia di tombolnya.
- Pak D (2026-12-28): "kasih harga coret, jadi 9rb per bulan selama masa perkenalan", 3 bulan. Paket bulanan menampilkan Rp29.000 dicoret dan Rp9.000 per bulan untuk 3 bulan pertama pelanggan baru, beserta harga sesudahnya. Paket tahunan: Rp290.000 dicoret, Rp230.000 untuk tahun pertama, sehingga tetap hemat 2 bulan (pilihan Pak D di kartu keputusan).
- Pembelian lewat Google Play dan App Store, diperiksa di server (Edge Function `premium-verify`). Aplikasi tidak pernah memberi Premium sendiri.
- Migration `041_premium_store.sql` (juga di `setup_all.sql`). Penjualan mati sampai dinyalakan; langkahnya di `docs/PREMIUM.md`. Di iPhone, Premium tidak tampil selama penjualan mati.

## Belum dirilis — fitur chat komunitas (2026-12-28)
- Pak D (2026-12-28): "di chat communities, tambahkan fitur untuk upload foto, video, announcement, apalagi yah kira2 fitur yang dibutuhkan komunitas", "calendar, ajakan ngumpul dll", dan "jalankan semua, sampai nmor 5".
- Halaman komunitas kini punya empat tab: Obrolan, Pengumuman, Kalender, dan Album.
- Anggota: kirim foto dan video (dengan pratinjau), ajak ngumpul, jawab Ikut/Mungkin/Tidak, buat polling. Pemilik dan admin: pengumuman, sematan (maks. 3), aturan yang dibaca sebelum bergabung. Pemilik mengangkat admin.
- Batas: video 30 detik dan 20 MB, 50 MB per orang, 150 MB untuk semua komunitas (paket gratis Supabase); semuanya di `private.settings`. Foto, video, polling, dan acara disembunyikan setelah 3 laporan. Pemeriksaan hewan tidak berlaku di chat.
- Pengingat acara hanya di dalam aplikasi; notifikasi HP belum aktif.
- Aplikasi lama tetap berjalan: foto, acara, dan polling tampil sebagai teks.
- Migration `040_community_media_events.sql` (also in `setup_all.sql`). Kebijakan v1.18.

## Belum dirilis — siapa yang bisa membuat komunitas (2026-12-28)
- Pak D (2026-12-28): komunitas yang ada tetap; terbuka untuk 10 pengguna lagi, setelah itu minimal 50 teman; "tidak ada minimal friend kalau premium".
- Satu komunitas per pengguna untuk 10 kesempatan terbuka. Anggota Premium dan pengguna dengan cukup teman tidak mengurangi kesempatan itu.
- Aturan dan angka terkini dijelaskan di tab Komunitas dan di halaman Buat komunitas; di iOS baris Premium hanya terlihat oleh anggota Premium.
- Migration `039_community_creation_rule.sql` (also in `setup_all.sql`). Kedua angka bisa diubah di server tanpa pembaruan aplikasi (lihat awal berkas migration).

## Belum dirilis — tombol tidak lagi tertutup navigasi HP, 1.0.0+43 (2026-12-28)
- Pak D (2026-12-28): "tombol publish terlalu ke bawah, terhalang tombol navigasi hp".
- Isi semua halaman kini berhenti di atas bilah navigasi sistem (tiga tombol atau garis gestur), termasuk unggah foto, formulir merchant, chat, dan lembar Edit profil.
- Halaman baru: bungkus `body` Scaffold dengan `SafeArea(top: false)`; `test/bottom_inset_test.dart` memeriksanya.
- Pak D (2026-12-28): "sebelum upload orang juga mau preview dulu". Tombol Pratinjau di halaman unggah memutar video (dengan suara) atau menampilkan foto utuh sebelum diterbitkan; tidak ada yang diunggah.

## Belum dirilis — foto hewan berpakaian tidak lagi salah ditolak (2026-12-28)
- Pak D (2026-12-28): "this is clearly a dog picture, can not uploaded, why?" dan "kalau gak hilangkan dulu restriction tersebut". Pemeriksaan foto dimatikan di server hari itu juga.
- Penyebab: lapisan akhir model terlalu sedikit melihat hewan berpakaian dan hewan bersama orang. Dilatih ulang dengan foto tambahan; foto poodle tadi kini lolos dengan nilai 0,98-0,99.
- Migration `038_photo_check_switch.sql` (also in `setup_all.sql`): pemeriksaan bisa dimatikan dan dinyalakan dengan satu pengaturan. Memasangnya tidak menyalakan pemeriksaan. Hanya server; aplikasi tidak perlu diperbarui.

## Belum dirilis — musik video pembuka (2026-12-28)
- Pak D (2026-12-28): "music/suara mengiringi video intro".
- Musik dan efek suara orisinal, dibuat dengan kode (tanpa rekaman atau pustaka pihak lain), selaras dengan gambar.
- Di aplikasi HP musik langsung berbunyi; tombol pengeras suara mematikannya dan pilihan itu diingat. Musik pengguna yang sedang diputar tidak dihentikan.
- Di web video mulai tanpa suara karena aturan browser; tombol pengeras suara menyalakannya.

## Belum dirilis — alamat web kumpaw.id (2026-12-27)
- Pak D (2026-12-27): "pasang di kumpaw.id saja, sekalian migrasi versi web ke domain situ".
- Undangan, pengumuman hewan hilang, dan pesan paket merchant kini memakai https://kumpaw.id.
- Masuk lewat Google/Facebook dan tautan lupa kata sandi di web kembali ke alamat tempat pengguna memulai.
- https://kumpaw.pages.dev tetap aktif: aplikasi yang sudah terbit dan halaman toko masih memakai halaman kebijakannya, jadi `LISTING.md` belum diubah.

## Belum dirilis — video pembuka (2026-12-27)
- Pak D (2026-12-27): video hewan nyata berkumpul, berubah menjadi kartun, lalu membentuk ikon Kumpaw, "untuk opening kalau orang buka web atau aplikasinya".
- Diputar sekali sehari per perangkat (5,6 detik, tanpa suara); ketuk di mana saja untuk melewati. Aplikasi tetap dimuat di belakangnya.
- Jika video tidak siap dalam 2,5 detik, atau "Kurangi gerakan" aktif, aplikasi langsung terbuka.
- Kode: `lib/opening_video.dart`; video: `assets/video/opening.mp4`. Tanpa migrasi.

## Belum dirilis — teks izin lokasi iOS (2026-12-27)
- Email Apple untuk build 1.0.0 (2002), ITMS-90683: `Info.plist` kini memuat `NSLocationAlwaysAndWhenInUseUsageDescription`. Aplikasi tetap hanya meminta izin "Saat Menggunakan App"; tidak ada lokasi latar belakang.

## Unreleased — child safety page, minimum age 13+, Play bundle on version bump
- **Minimum age 13+** (Pak D, 2026-12-27): Terms, Privacy and Child Safety set 13 as the floor; 13-17 only with parent/guardian consent. Sign-up and policy consent checkboxes now state the age. Policies v1.17 (existing users are asked to agree again). App Store rating 13+.
- Workflow "Android AAB (Google Play)" also runs on main when pubspec.yaml changes (each version bump yields a signed .aab artifact).
- New policy page "Standar Keselamatan Anak" / "Child Safety Standards" (legal/child-safety.md + legal/en), required by Google Play for social apps: CSAE/CSAM ban, 13+ (under 18 with parental consent), in-app Laporkan + email reporting, removal, reporting to Polri/NCMEC, contact point. Listed in the app with the other policies.

## Belum dirilis — halaman masuk dan daftar teman (2026-12-27)
- Pak D (2026-12-27): tombol Google dan Facebook dengan warna khasnya, persetujuan privasi wajib untuk pengguna baru, tombol cari teman dan undang lebih kecil di bawah daftar teman.
- **Masuk:** Facebook biru dengan logo putih; Google putih dengan logo empat warna (aturan merek Google).
- **Persetujuan:** akun baru lewat Google, Facebook, atau Apple harus mencentang Syarat & Ketentuan dan Kebijakan Privasi sebelum aplikasi terbuka, atau menghapus akunnya. Pendaftaran email tetap mencentang di formulir. Versi dan waktunya dicatat di `private.consent_log`. Akun lama tidak ditanya.
- **Teman:** kartu "Cari teman" dan "Ajak teman" pindah ke bawah daftar teman; tombolnya 80% dari ukuran semula.
- Migration `035_signup_consent.sql` (also in `setup_all.sql`). Kebijakan Privasi v1.16.

## Belum dirilis — gambar profil komunitas (2026-12-27)
- Pak D (2026-12-27): "untuk communities, ada pilihan untuk upload gambar profile communities tersebut".
- Pemilik komunitas bisa menambah, mengganti, dan menghapus gambar profil saat membuat komunitas atau lewat Info komunitas > "Ubah info & gambar". Gambar tampil di daftar komunitas, pencarian, judul obrolan, dan Info komunitas; tanpa gambar tetap huruf pertama nama.
- Logo boleh: pemeriksaan "foto harus ada hewan" tidak berlaku untuk gambar komunitas. Anggota bisa melaporkan gambar; setelah 3 pelapor tepercaya gambar disembunyikan.
- Gambar dengan latar transparan kini diberi latar putih (sebelumnya bisa menjadi hitam), berlaku untuk semua unggahan foto.
- Kebijakan v1.15: Privasi dan Pedoman Komunitas menyebut gambar profil komunitas.
- Migration `036_community_photo.sql` (also in `setup_all.sql`).

## Belum dirilis — animasi transisi halaman (2026-12-27)
- Pak D (2026-12-27): "setiap pergantian page, tambahkan animasi transisi agar tampilan lebih menarik".
- Halaman baru meluncur dari kanan sebagai kartu membulat, halaman lama mundur sedikit; menutup halaman memutar kebalikannya. iPhone tetap memakai geseran bawaan agar usap-kembali berfungsi.
- Tab bawah, pilih bahasa, dan masuk/keluar akun berganti dengan geser dan pudar.
- "Kurangi gerakan" di pengaturan HP mematikan animasi ini.
- Kode: `lib/transitions.dart`. Layar baru dengan `MaterialPageRoute` otomatis ikut.

## Belum dirilis — diskon merchant untuk pengguna Premium (2026-12-27)
- Pak D (2026-12-27): "untuk pengguna premium, tawarkan diskon dari merchant, berarti siapkan juga bentuk kerjasama tersebut".
- **Merchant** (Layanan > Kerja sama diskon Premium; web dan Android): semua usaha terverifikasi, Dasar maupun Pro, dapat menawarkan maksimal 3 diskon (persen atau rupiah) tanpa biaya. Setiap diskon mencatat persetujuan ketentuan kerja sama.
- **Pengguna Premium** (Layanan > Diskon Premium): daftar diskon dan kode 6 angka yang berlaku 15 menit. Merchant memeriksa kode di aplikasi dan tidak melihat identitas anggota.
- **Admin** (Layanan > Diskon merchant untuk Premium): melihat dan menghentikan diskon dengan alasan.
- Premium sendiri belum dijual. Pengguna lain hanya melihat jumlah diskon yang sudah disiapkan. Aplikasi iOS tidak menampilkan apa pun sebelum pengguna memiliki Premium.
- Kebijakan v1.14: Ketentuan Merchant bagian 5 (baru), Promo, dan Privasi.
- Migration `037_member_discounts.sql` (also in `setup_all.sql`).

## Belum dirilis — langganan bulanan merchant (2026-12-26)
- Pak D (2026-12-26): "gimana kalau langganan bulanan saja?" dan "ok setuju". Menggantikan komisi booking.
- **Paket:** Dasar gratis; Pro Rp199.000 per bulan (tampil paling atas dengan label "Bersponsor", promo, booking); usaha baru mendapat Pro gratis 3 bulan, satu kali per usaha.
- **Merchant (web saja):** Layanan > Paket usaha saya: buat tagihan 1/3/6/12 bulan, transfer dengan kode, tekan "Saya sudah transfer". Aplikasi Android dan iOS tidak menampilkan harga atau ajakan membayar (aturan App Store dan Google Play).
- **Admin:** Layanan > Langganan merchant: isi rekening Kumpaw, konfirmasi "Uang sudah masuk", lihat masa berlaku setiap usaha.
- **Booking dan promo dibuka** untuk usaha Pro: tombol "Minta booking" di detail usaha, daftar booking di Layanan, dan halaman "Kelola promo".
- Kebijakan v1.12: Ketentuan Merchant (paket dan biaya, tanpa komisi), Pembayaran, dan Privasi.
- Migration `034_merchant_subscription.sql` (also in `setup_all.sql`).

## Belum dirilis — verifikasi nomor HP (2026-12-22)
- Pak D (2026-12-22): "ok pasang semua fitur itu agar bisa bekerja real". Users can verify their own number with a WhatsApp code so friends can find them by number (matching existed since 007, but no number could ever be verified).
- **Off until activated** (docs/PHONE_VERIFICATION.md): setting `phone_verification_enabled` = 0 (2 = test mode, admins only). While off, the app hides the feature, says that number search is not active, and no longer sends hashed phone numbers from the address book.
- Migration `026_phone_verification.sql` (also in `setup_all.sql`): permit check before every paid message (Indonesian mobile numbers only, existing accounts only, 5 per account and per number and 200 in total per 24 h), masked own number, removal of the number.
- Edge Function `send-otp`: Supabase Auth "Send SMS" hook that sends the code through the WhatsApp Cloud API. Refuses sign-up and sign-in by phone.

## Belum dirilis — pencarian (2026-12-26)
- Pak D (2026-12-26): "siapkan fitur search juga".
- **Halaman Cari** (ikon kaca pembesar di tab Anabul, atau kotak cari di Jelajah): satu kata kunci mencari unggahan, hewan, orang, komunitas, usaha, dan tagar sekaligus, dengan saringan per jenis. Kata seperti "kucing" atau "dog" juga mencari menurut jenis hewan, dan "grooming" menurut kategori usaha.
- Kotak cari tagar di Jelajah diganti halaman ini; tagar populer tetap ada di Jelajah.
- **Privasi:** unggahan "Teman", unggahan tersembunyi, dan pengguna yang memblokir/diblokir tidak pernah muncul. Orang hanya bisa ditemukan lewat nama oleh temannya, atau bila ia menyalakan "Orang lain bisa menemukan saya lewat nama" (bawaan mati, tercatat di `private.consent_log`). Permintaan pertemanan dari pencarian tidak membuka profil sebelum diterima.
- Migration `033_search.sql` (also in `setup_all.sql`): RPC `search_people`, `search_pets`, `search_posts`, `set_name_searchable`; `can_view` dan `request_connection` disesuaikan. Kebijakan Privasi v1.10 menyebut pencarian.

- Migration `033_search.sql` (also in `setup_all.sql`): RPC `search_people`, `search_pets`, `search_posts`, `set_name_searchable`; `can_view` dan `request_connection` disesuaikan. Kebijakan Privasi v1.11 menyebut pencarian.

## Belum dirilis — link Google Maps di formulir merchant (2026-12-26)
- Pak D (2026-12-26): "di form daftar bisnis, merchant bisa masukan titik google maps lokasi usaha mereka".
- Formulir "Daftarkan usaha" punya isian opsional "Link Google Maps lokasi usaha". Yang diterima: link Google Maps (termasuk teks yang dibagikan aplikasi Google Maps) atau koordinat. Link situs lain ditolak oleh aplikasi dan database.
- Admin: Layanan > Pendaftar merchant > pilih pendaftar > tombol "Buka di Google Maps".
- Jika link memuat koordinat, peta "Tandai lokasi usaha" langsung terbuka di titik itu. Link pendek dari aplikasi Google Maps tidak memuat koordinat, jadi titiknya tetap ditandai sendiri oleh pemilik usaha.
- Link hanya dilihat tim Kumpaw dan tidak tampil di peta. Kebijakan Privasi v1.10.
- Migration `030_merchant_maps_link.sql` (also in `setup_all.sql`). Aplikasi versi lama tetap bisa mengirim formulir.

## Belum dirilis — feed yang membuat betah (2026-12-26)
- Pak D (2026-12-26): "buatkan algoritma juga agar orang bisa tertarik terus melihat feed".
- **Selalu ada yang baru:** unggahan yang sudah dilihat mundur 96 jam dalam urutan. Pemilik yang sering Anda beri reaksi atau komentari naik, dan unggahan yang lama dilihat ikut mengajari feed. Pilihan Suka / Tidak suka tetap berbobot terbesar.
- **Variasi:** unggahan kedua dan seterusnya dari pemilik yang sama mundur 8 jam, sehingga satu orang tidak memenuhi feed.
- **"Disarankan untuk Anda":** setelah kabar teman habis, unggahan publik pengguna lain tampil di bawahnya.
- **Gulir tanpa henti:** halaman berikutnya dimuat otomatis. Di akhir muncul "Anda sudah melihat semuanya". Membuka unggahan tidak lagi mengembalikan feed ke awal.
- **Privasi:** catatan lihat (unggahan dan lamanya) hanya untuk pengguna itu sendiri, disimpan 60 hari, dan dapat dimatikan di "Hewan kesukaan" > "Feed belajar dari aktivitas saya" (sekaligus dihapus). Kebijakan v1.9.
- Migration `032_feed_engagement.sql` (also in `setup_all.sql`, setelah 029): tabel `pet_post_views`, `feed_learning`; RPC `record_post_views`, `my_feed_learning`, `set_feed_learning`; `ranked_feed` dengan tanda tangan yang sama. Angka diatur di `private.settings` (`feed_*`).

## Belum dirilis — feed sesuai hewan kesukaan (2026-12-26)
- Pak D (2026-12-26): "buatkan algoritma feed yang ditunjukan sesuai peliharaan kesukaan mereka ... siapkan page khusus agar pengguna bisa memilih feed apa yang mereka suka, dan tidak suka".
- **Halaman "Hewan kesukaan"** (baris di atas Kabar teman dan Jelajah): setiap jenis hewan ditandai Suka, Biasa, atau Tidak suka. Pilihan bersifat pribadi.
- **Urutan feed:** waktu unggahan ditambah keunggulan jam: hewan yang disukai +72 jam di Jelajah dan +24 jam di Kabar teman; jenis hewan sendiri serta unggahan yang diberi reaksi/disimpan 60 hari terakhir paling banyak sepertiganya; reaksi dan komentar di Jelajah maksimal +24 jam. Hewan yang tidak disukai tidak ditampilkan (unggahan sendiri tetap tampil). Profil, tagar, dan Tersimpan tidak disaring.
- **Jenis hewan baru:** Hamster, Landak, Sugar glider, Kura-kura. Jenis hewan yang sudah terdaftar dapat diganti di halaman edit hewan.
- Kebijakan Privasi v1.8 menyebut pilihan hewan kesukaan dan cara feed diurutkan.
- Migration `029_feed_preferences.sql` (also in `setup_all.sql`; 028 dipakai PR lain): tabel `feed_preferences`, RPC `my_feed_preferences`, `set_feed_preferences`, `ranked_feed`; angka urutan diatur di `private.settings` (`feed_*`). `pet_feed` dan `explore_posts` tidak berubah, jadi versi aplikasi lama tetap berjalan; aplikasi baru memakai urutan lama bila migration belum ada.

## Belum dirilis — foto harus ada hewannya (2026-12-26)
- Pak D (2026-12-26): "foto yang diupload harus ada binatangnya, tidak boleh manusia saja atau lokasi saja".
- Foto di tab Anabul diperiksa saat diterbitkan. Foto orang saja, tempat, makanan, atau barang ditolak dengan pesan yang jelas; foto orang bersama hewan boleh. Video belum diperiksa.
- Pemeriksaan oleh Edge Function baru `check-post-photo` dengan model kecil di server sendiri: tanpa layanan berbayar, foto tidak dikirim ke pihak lain, ukuran aplikasi dan web tidak bertambah. Cara kerja, akurasi, dan panduan admin: docs/ANIMAL_CHECK.md.
- Aplikasi versi lama tetap bisa mengunggah; fotonya baru terlihat orang lain setelah lolos pemeriksaan (biasanya 1-2 menit).
- Berkas milik unggahan yang sudah terbit tidak bisa lagi diganti dengan berkas lain bernama sama.
- Migration `028_photo_animal_check.sql` (also in `setup_all.sql`). Kebijakan v1.8 (Privasi, Pedoman Komunitas).

## 1.0.0 — rilis App Store pertama (2026-12-26)
- Versi aplikasi dinaikkan ke 1.0.0 agar sama dengan versi 1.0 di App Store Connect (nomor versi build iOS harus sama dengan versi di halaman App Store).
- Berisi semua perubahan di bawah sejak 0.7.2: kebijakan v1.7 tanpa label alpha, teks isi minimal 14 px, jejak kaki untuk Flash dan reaksi.

## Belum dirilis — kebijakan siap App Store (2026-12-25)
- Pak D (2026-12-25): "perbaiki yang kamu bisa perbaiki sekarang".
- Kebijakan Privasi, Syarat & Ketentuan, Merchant, dan Pembayaran v1.7: tidak lagi menyebut "alpha tertutup", "versi untuk pengujian", atau "data uji dapat direset" (App Store 2.2 menolak app berlabel beta/uji).
- Kebijakan Privasi menyebut Masuk dengan Apple, termasuk email penerusan "Sembunyikan Email Saya".

## Belum dirilis — QA 25 Des: ukuran teks, avatar profil, label status (2026-12-25)
- Pak D (2026-12-25): "perbaiki yang kamu bisa perbaiki sekarang" (temuan Low QA harian 25 Des).
- Teks isi kembali minimal 14 px agar mudah dibaca: `bodyMedium` 13,5 → 14, `bodyLarge` 14,5 → 15, `bodySmall` 12 → 12,5, `labelLarge` 13,5 → 14, `labelMedium` 11,5 → 12. Judul tetap ringkas (ukuran judul tidak berubah).
- Beranda: baris avatar + "Foto profil" diberi jarak 16/20 px sehingga tidak lagi menimpa tombol di atas dan label "Tentang saya".
- Label status pet hilang "Disembunyikan" / selesai / kedaluwarsa memakai #7A5A44 (kontras 6,2:1 dengan teks putih; sebelumnya #A08A78, 3,3:1).
- Halaman Hapus Akun (ID/EN) kini menyebut unggahan, komentar, reaksi, unggahan tersimpan, Flash, pengumuman pet hilang, lokasi live, dan pencabutan akses Sign in with Apple.
- Tidak ada perubahan database.

## 0.7.2 — pindai mikrocip hewan (2026-12-22)
- Pak D (2026-12-22): "adakan fitur untuk baca chip peliharaan, dan langsung menulis datanya di profile pet tersebut".
- **Pindai mikrocip** (edit hewan > tombol "Pindai mikrocip"): alat baca chip Bluetooth/USB dalam mode keyboard (HID) mengetik nomor, aplikasi memeriksanya dan langsung menyimpannya ke profil hewan itu. Nomor juga bisa diketik manual. Mengganti nomor lama, atau menyimpan nomor pendek (9-10 karakter, chip non-ISO), meminta konfirmasi.
- Ponsel tidak bisa membaca chip langsung: chip hewan 134,2 kHz (ISO 11784/11785), NFC ponsel 13,56 MHz. Chip hanya berisi nomor, bukan nama atau data pemilik.
- Pemeriksaan nomor: 15 angka, kode 999 (chip uji) dan nomor di atas batas 38 bit ditolak, pindaian ganda digabung.
- Nomor tetap privat kecuali pemilik menampilkannya. Tidak ada perubahan database (kolom sudah ada sejak migration 005) dan tidak ada izin perangkat baru.

## Belum dirilis — ciri khas Kumpaw: jejak kaki (2026-12-24)
- Pak D (2026-12-24) menyetujui saran agar tampilan lebih khas Kumpaw sebelum diajukan ke App Store (pedoman 4.1).
- Avatar Flash kini berbentuk jejak kaki (avatar sebagai bantalan, empat jari di atasnya) menggantikan cincin gradasi.
- Tombol utama di bawah foto, ketuk dua kali, dan suka komentar memakai jejak kaki. Reaksi cepatnya sekarang "Tos kaki" 🐾; ❤️ Suka tetap ada di pilihan reaksi dan reaksi lama tidak berubah.
- Aktivitas memakai ikon lonceng. Label tautan usaha menjadi "Media sosial atau website".
- Tidak ada perubahan database.
- Verified: flutter test 187/187, flutter analyze 0 errors/warnings.

## Belum dirilis — feed ala Instagram dan font lebih kecil (2026-12-24)
- Pak D (2026-12-24): "buat font kumpaw di app sedikit lebih kecil agar lebih menarik, tampilan pet social media juga masih kurang menarik, saya perlu fitur2 yang ada di instagram di masukan juga".
- **Font** sekitar 10% lebih kecil di seluruh app (teks isi 15 → 13,5; judul bar 22 → 19; tombol 16 → 14,5; paling kecil 11) dan jarak huruf lebih rapat. Tinggi tombol tetap minimal 48.
- **Tampilan:** foto feed selebar layar, header ringkas, keterangan dengan nama tebal, komentar terbaru di bawah foto, waktu singkat ("3 jam"); Jelajah berupa mosaik; tombol unggah pindah ke bar atas sehingga tidak menutupi foto.
- **Fitur baru:** ketuk dua kali untuk suka, simpan unggahan (pribadi, tab "Tersimpan" di profil), balas dan suka komentar, tagar (#) yang bisa diketuk dan dicari, serta halaman Aktivitas dengan angka baru.
- Tagar tidak pernah menampilkan unggahan khusus teman kepada orang yang bukan teman. Tidak ada yang bisa melihat siapa yang menyimpan unggahan.
- Migration `027_social_feed.sql` (also in `setup_all.sql`; 023, 025 dan 026 dipakai PR lain dan tidak diperlukan). Older app versions keep working.
- Kebijakan Privasi v1.6 (simpanan, balasan, tagar, Aktivitas).
- Verified: pgTAP 936/936 (56 baru), flutter test 187/187 (10 baru; uji dua akun dilewati karena tidak ada server Supabase lokal), flutter analyze 0 errors/warnings.

## Belum dirilis — cabut akses Apple saat akun dihapus (2026-12-23)
- Pak D (2026-12-23) menyetujui perbaikan temuan QA A1 sebelum review Apple (App Store 5.1.1(v), Apple TN3194).
- Pengguna yang masuk dengan Apple: sebelum akun dihapus, lembar Apple muncul sekali lagi, lalu Edge Function baru `apple-revoke` mencabut akses Kumpaw di Apple. Token Apple tidak pernah disimpan. Hanya akun Apple yang tertaut ke akun Kumpaw itu yang bisa dicabut.
- Bila pengguna menutup lembar Apple atau pencabutan gagal, akun tetap bisa dihapus dan cara mencabut sendiri ditampilkan.
- `supabase-deploy.yml` men-deploy `apple-revoke`. Perlu secret `APPLE_SIGNIN_KEY_ID` dan `APPLE_SIGNIN_KEY_P8` (docs/SUPABASE_DEPLOY.md).

## Belum dirilis — merchant nyata di peta (2026-12-22)
- Pak D (2026-12-22): "ok pasang semua fitur itu agar bisa bekerja real".
- Pendaftar menandai lokasi usaha dan memberi persetujuan tampil (terpisah dari persetujuan formulir); setelah admin menyetujui, usaha tampil di peta dan di daftar kategori tab Layanan. Pemilik dapat menghapusnya kapan saja.
- Kotak masuk admin menunjukkan titik lokasi dan apakah usaha sudah bisa tampil.
- 15 merchant contoh dihapus; label "Segera hadir" pada kategori merchant dihapus.
- Migration `024_real_merchants.sql` (also in `setup_all.sql`). Older app versions keep working; their applicants give the consent after updating.
- Kebijakan Privasi dan Ketentuan Merchant v1.5.
- Verified: pgTAP 880/880 (36 baru), flutter test 172/172 (4 baru), flutter analyze 0 errors/warnings. Peta di layar pemilih titik belum dilihat dengan gambar peta sungguhan (server peta tidak terjangkau dari lingkungan uji).

## Belum dirilis — uji dua akun dan perbaikan chat (2026-12-22)
- Pak D (2026-12-22): "ok pasang semua fitur itu agar bisa bekerja real".
- Diperbaiki: setelah layar chat ditutup, daftar teman berhenti menerima pesan baru (dua langganan Realtime dengan nama sama). Kini satu langganan dipakai bersama, dan tanda "Dibaca" muncul langsung.
- Permintaan teman kini muncul sendiri: tab Teman dimuat ulang saat dibuka, tiap 20 detik selama tampil, dan saat kembali ke aplikasi. Chat dan Flash juga dimuat ulang saat kembali ke aplikasi.
- Menu baru di chat dan di profil orang lain: Laporkan, Hapus teman, Blokir. Sebelumnya teman tidak dapat dilaporkan atau diblokir dari sana.
- Teks Beranda tidak lagi menyebut lokasi live belum tersedia.
- Baris Flash tidak lagi hilang saat koneksi terputus sesaat.
- Uji baru `test/e2e_two_accounts_test.dart`: kode klien aplikasi dengan tiga akun di server Supabase lokal (teman, chat, blokir, laporan, Flash, lokasi live, unggahan, hapus akun). Dilewati bila server lokal tidak ada.

## Belum dirilis — profil otomatis untuk akun baru (2026-12-22)
- Akun yang belum menekan "Simpan profil" tidak punya baris `profiles`, sehingga menambah hewan dan mengirim Flash gagal, dan bio tidak tersimpan.
- Migration `022_profile_on_signup.sql` (also in `setup_all.sql`): trigger on `auth.users` creates the profile (first name from the provider, else "Pemilik anabul"), and existing accounts without a profile get one. No app update needed.

## 0.7.1 — lokasi live, kotak masuk pendaftar merchant, varian iOS (2026-12-21)
- Pak D (2026-12-21): "lokasi live saya perlu diaktifkan ... pastikan merchant2 bisa daftar beneran, setidaknya formnya masuk ke saya" and "saya setuju ... bedakan versi ios".
- **Lokasi live untuk teman** (Beranda, kartu "Lokasi live"): opt-in 15/30/60 menit, lokasi tepat dikirim tiap 15 detik selama aplikasi terbuka, hanya teman (diterima, tidak diblokir) yang melihat; daftar "Teman yang sedang live" membuka peta dengan lingkar akurasi dan tombol rute (Google Maps). Hanya posisi terakhir disimpan (tidak ada riwayat), dihapus saat Hentikan / akun dihapus. Migration 020: table live_locations, RPC start/update/stop/my/friends_live_location(s), settings live_min_update_seconds 5, live_stale_minutes 10, max_live_starts_per_day 30.
- **Kotak masuk pendaftar merchant** (Layanan > "Pendaftar merchant", hanya untuk admin di private.admins): jumlah pendaftar baru, filter status, detail, tombol WhatsApp (dengan salam), telepon, email, lihat dokumen (signed URL 10 menit), ubah status (dihubungi/disetujui/ditolak) dengan catatan internal. RPC admin_* (migration 020) + storage policy merchant_docs_admin_read. Admin ditambahkan lewat SQL editor: `insert into private.admins(user_id) values ('<uuid>')`.
- **Email instan** untuk setiap pendaftar merchant baru (migration 021): trigger memanggil Resend lewat pg_net. Aktif setelah dua secret Vault dibuat: resend_api_key dan kumpaw_notify_email. Tanpa secret: tidak ada yang dikirim, pendaftaran tetap jalan.
- **Varian iOS** (App Store 2.1/2.2): build iOS menyembunyikan merchant demo di peta, kartu "Merchant segera hadir", kategori "Segera hadir", dan Premium; formulir pendaftaran usaha tetap ada dengan teks netral. Android/web tidak berubah.
- iOS TestFlight workflow: `flutter build ios --config-only --no-codesign` (first run failed: "No valid code signing certificates were found"; signing is done by xcodebuild with the ASC API key) and ASC_KEY_P8 normalised (CRLF, one-line paste, base64) after "invalidPEMDocument".
- bootstrap.sh: Android ACCESS_FINE_LOCATION, teks izin lokasi iOS menyebut lokasi live. Kebijakan Privasi v1.4 (lokasi live, Resend sebagai prosesor). LISTING.md: izin lokasi presisi untuk Play.
- Verified: flutter test 168/168 (11 baru), flutter analyze 0 errors/warnings, pgTAP 840/840 (54 baru: 020 49, 021 5).

## 0.7.0 — iOS / App Store preparation (2026-12-21)
- Pak D (2026-12-21): "saya sekarang sudah jadi Apple developer, siapkan semua app saya untuk rilis di app store jg".
- New workflow "iOS (TestFlight)" (manual run or ios-* tag) on macos-26 / Xcode 26: bootstrap, analyze, test, archive with automatic signing through an App Store Connect API key and upload to App Store Connect. Build number = 1000 + run number (unique per upload). Secrets: APPLE_TEAM_ID, ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8. Pull requests build iOS unsigned as a check.
- **Sign in with Apple** (App Store guideline 4.8, required because Google/Facebook are offered): the iOS app always shows "Masuk dengan Apple" first and uses the native Apple sheet (`sign_in_with_apple` 8.2.0, nonce, `signInWithIdToken`). Supabase Apple provider must list `com.qodetech.kumpaw` under Client IDs. Android/web unchanged (still from OAUTH_PROVIDERS).
- bootstrap.sh (iOS): NSMicrophoneUsageDescription (video with sound), ITSAppUsesNonExemptEncryption=false, Runner.entitlements with Sign in with Apple, iPhone only (TARGETED_DEVICE_FAMILY = 1, no iPad screenshots needed).
- Removed "Alpha" from the sign-in title and the "Connected alpha" note (App Store guideline 2.2 rejects beta/alpha labels).
- Verified: flutter test 157/157 (1 new), flutter analyze 0 errors/warnings, bootstrap generates the iOS project with the entitlement and plist keys. No database change.

## 0.7.0+36 — Google Play testing build (2026-12-16)
- New workflow "Android AAB (Google Play)" (manual run) builds a signed app bundle with the Play upload key from repository secrets (PLAY_UPLOAD_KEYSTORE_B64, PLAY_UPLOAD_STORE_PASSWORD, PLAY_UPLOAD_KEY_PASSWORD, PLAY_UPLOAD_KEY_ALIAS); fails if the key is missing or debug. Pull requests build it unsigned as a check.
- bootstrap.sh: release signing from android/key.properties (CI only, never committed), compile/target SDK at least 36 for Play.
- New public page "Hapus Akun" (legal/delete-account.md, ID + EN) for Play's account deletion URL: https://kumpaw.pages.dev/legal/delete-account.html
- branding/play-store: listing text (ID + EN), data safety and content rating answers (LISTING.md), seven 1080x1920 screenshots.
- Play version code 36 (above main builds). No database change.

## 0.7.0-dev (2026-12-14) — reaksi unggahan anabul selain "suka"
- Pak D (2026-12-14): "pada page anabul, siapkan tombol lain selain love, seperti kagum, amaze, dll".
- **Six reactions** on every pet post: ❤️ Suka, 🥰 Gemas, 😂 Lucu, 🤩 Kagum, 😢 Sedih, 🐾 Tos kaki (EN: Like, Adorable, Funny, Amazed, Sad, Paw five). One reaction per person per post; choosing another one replaces it.
- **How:** tap the heart = Suka (tap again to remove); the new 😊+ button next to it, or a long-press on the heart, opens the reaction picker (with "Hapus reaksi saya"). When my reaction is not Suka, the heart shows my emoji. Next to it: the three most used emojis and the total, e.g. "🤩 🥰 12", in the feed, Jelajah, grid detail and profiles.
- **Who reacted:** the post owner taps the total to see the list (name + reaction); other users only see the counts. Blocked users are hidden.
- Profile header stat "Suka" is now "Reaksi" (counts all reactions); profile stats no longer overflow on narrow phones.
- Migration `019_post_reactions.sql` (also in `setup_all.sql`): column `pet_post_likes.reaction` (default `love`), RPCs `react_post`, `post_reaction_summary` (max 60 posts per call), `post_reactors` (owner only). `like_count` keeps counting all reactions and `toggle_post_like` still works, so older app versions keep working.
- Verified: pgTAP 786/786 (25 new in `post_reactions.test.sql`), flutter test 150/150 (4 new), flutter analyze 0 errors/warnings.

## 0.6.10-dev (2026-12-14) — satu bahasa, pilihan bahasa selalu terlihat
- Pak D (2026-12-14): "pilihan bahasa juga belum terlihat, saya maunya pakai satu bahasa saja, user bisa memilih". Cause: since the tab reorder the app opens on Anabul, but the ID/EN button (0.6.8) was only on Beranda (now the far-right tab).
- **First start asks for the language**: one screen "Pilih bahasa / Choose your language" with Bahasa Indonesia and English. Asked once; the choice is saved on the device. Indonesian stays the default for existing installs that never chose (unless the device is English, as before).
- **ID/EN button in the top bar of every main tab** (Anabul, Teman, Komunitas, Layanan, Beranda) and on the sign-in screen; Menu → Bahasa / Language stays.
- **Database messages in one language**: the server sends "English / Indonesia" in one message; the app now shows only the chosen half (`lib/l10n/server_messages.dart`, every `raise exception` checked by a test). The few English-only server messages and Supabase sign-in errors (wrong password, email not confirmed, too many attempts…) are shown in Indonesian when Indonesian is chosen.
- **Policies in English**: `legal/en/*.md` (translations, each says the Indonesian version prevails, UU 24/2009) → `assets/legal/en/` in the app and `/legal/en/*.html` on the web. In English mode the app opens the English text; Indonesian mode is unchanged.
- Verified: flutter test, flutter analyze 0 errors/warnings, `tool/build_legal.py --check`.

## Unreleased — urutan tab bawah: Anabul di kiri, Beranda di kanan (2026-12-13)
- **Tab bawah diurutkan ulang** (Pak D 2026-12-13: "tab beranda taro paling kanan saja, paling kiri ganti jadi anabul"): Anabul · Teman · Komunitas · Layanan · Beranda. Aplikasi sekarang **terbuka di tab Anabul**. Jika fitur Anabul belum aktif (migration 014 belum dijalankan) tab Anabul tetap tersembunyi dan aplikasi terbuka di Beranda (paling kanan). Ikon ikut labelnya (Anabul = tapak, Beranda = rumah, dari 0.6.9). Pilihan bahasa tidak berubah (label lewat `tr()`, tidak ada teks baru).
- Verified: flutter test 146/146 (2 tes baru: urutan tab + tab awal), flutter analyze 0 error/warning.

## 0.6.9-dev (2026-12-13) — brand baru (kuning-cokelat)
- Pak D (2026-12-13): "gunakan desain2 ini, aplikasikan ke tema app" with the brand pack (K icon, horizontal logo, cat-and-dog mascot, social media previews).
- **Colours:** logo yellow `#FCC528`, cocoa brown `#4E2D17` (text), cream `#FFF7E4` (background), mascot orange `#F28C38` (accents), deep orange `#9C4A0E` (links, text buttons, destructive buttons). Main buttons and floating buttons are yellow with brown text (7.7:1); outline buttons have a brown border; the selected tab is light yellow. Placeholders, avatars and chat bubbles use the warm yellow/beige tones instead of teal and peach. Titles use Fredoka Bold like the brand previews; text stays Nunito.
- **WCAG AA kept:** every text colour is >= 4.5:1 on white, cream and the light fills (checked in `test/qa_fixes_test.dart`). Three spots that used light coral for text/icons/buttons now use the deep orange. White on the mascot orange (used in the social previews' pills) is only 2.4:1, so the app never uses it.
- **App icon** (Android launcher + round + adaptive with brown K on yellow, iOS, web favicon/PWA/apple-touch, Play Store 512), **launch screen** (brown K on yellow), **splash images and Play feature graphic** (mascot + logo on cream) regenerated from the brand pack. Web loading screen and PWA colours: cream / yellow.
- **Sign-in and demo start screen** show the mascot and the horizontal logo; the K icon replaces the old logo in the demo top bar.
- **Tab icons:** Anabul = paw, Beranda = house (rounded, filled when selected).
- Policy web pages use the new colours.
- Originals in `branding/source/brand-2026-12/`. Previews `tool/preview/*.png` re-rendered.

## 0.6.8-dev (2026-12-13) — tombol bahasa selalu terlihat
- Pak D (2026-12-13): "versi web kumpaw belum ada pilihan bahasa". After signing in, the language choice was only inside the ⋮ menu of Beranda. The **ID/EN button now sits in the Beranda top bar** (same button as on the sign-in screen); Menu → Bahasa / Language stays.
- Verified: flutter test 144/144 (1 new in `l10n_test.dart`), flutter analyze 0 errors/warnings.

## Unreleased — deploy Supabase otomatis (2026-12-13)
- **Migration dan Edge Function bisa dipasang tanpa komputer** (Pak D 2026-12-13: hanya punya tablet). Workflow GitHub Actions `supabase-deploy.yml`: mode **cek** (rencana saja) dan **jalankan** dari tab Actions, lalu otomatis setiap merge ke `main` yang mengubah `supabase/migrations/` atau `cleanup-post-media`. Migration 001-018 yang dulu dijalankan di SQL Editor dikenali lewat objek penanda dan hanya dicatat (`supabase_migrations.schema_migrations`); setiap migration satu transaksi. Edge Function `cleanup-post-media` di-deploy, `CLEANUP_TOKEN` dipasang, jadwal pg_cron harian 03.30 WIB, lalu diuji sekali. Panduan tablet: `docs/SUPABASE_DEPLOY.md`.
- Verified (Postgres 16 + PostGIS lokal): DB dengan 001-015 + 017 sudah jalan → 16 dicatat, 016 dan 018 dijalankan, run kedua tidak melakukan apa-apa; DB kosong → 001-018 berhasil; migration yang gagal dibatalkan utuh (dengan dan tanpa begin/commit). pgTAP lost_pets 99, flash 90, kata_kasar 80, pet_posts 115 lulus di DB hasil workflow.

## 0.6.7-dev (2026-12-13) — profil ala Instagram + Flash
- **Profil baru (Instagram-style, warna Kumpaw)** (Pak D 2026-12-13: "tampilan profile di kumpaw coba bagusin, seperti tampilan dan fitur2 yang ada di instagram"). Same layout for "Profil saya" and other owners' profiles: large avatar with a Flash ring, numbers Unggahan / Teman / Suka (1,2 rb / 1.2K), name, pets line, bio; **Edit profil** (name, bio and photo in one sheet, offensive words refused) and **Bagikan profil** (WhatsApp / email / copy), or Tambah teman / Chat on other profiles; **pet circles ("sorotan")** filter the grid to one pet; tabs **Semua** (grid), **Video** and **Anabul** (pet cards with pedigree details). WCAG AA contrast kept (coral #BF4434).
- **Flash** (Pak D: "bukan stories tapi lebih seperti instant, tapi namanya flash"): a photo taken with the camera right now (not from the gallery), optional caption (100), sent to all friends. Circles above "Kabar teman": ⚡ Flash, Flash saya (archive), and each friend with new Flash (count badge). Opening a Flash marks it as seen: it is gone for that friend (10-minute grace so the picture can load), and for everyone after 24 h. Friends can react (❤️ 😂 😮 😢 🐾), reply by chat, **Bisukan Flash** or **Laporkan Flash** (admin queue, "[flash <id>]"). The owner sees who opened it and their reaction and can delete (unsend) it; the private archive keeps Flash 7 days. Strangers, pending requests and blocked users never see Flash. Photos re-encoded to max 1080 px, EXIF/GPS removed.
- **Storage limits (Supabase Free):** private bucket `flash`, JPEG only, 1 MB per photo; storage upload policy checks 3 unattached files, 20 uploads/hour, 30 MB per account and 100 MB project-wide; 30 Flash per day. Expired archives and leftovers are deleted by the app (own files) and by the daily Edge Function `cleanup-post-media` (now also cleans `flash`; redeploy it).
- All new texts are in both languages (68 new entries in `strings_en.dart`).
- Profile grid filters: `profile_posts` takes optional `only_pet` / `only_kind` (old 3-argument calls still work).
- Migration `018_flash.sql` (also in `setup_all.sql`, run after 016 and 017): tables `flashes`, `flash_views`, `flash_mutes`; RPCs `create_flash`, `delete_flash`, `flash_tray`, `friend_flashes`, `open_flash`, `react_flash`, `my_flashes`, `flash_viewers`, `flash_status`, `set_flash_mute`, `my_flash_cleanup`, `admin_flash_cleanup` (service role); profanity trigger on Flash captions. Until 018 is run the app simply hides Flash.
- Policies v1.3: Privacy Policy (what Flash stores, who sees it, 7-day retention, screenshots cannot be prevented) and Community Guidelines (Flash section).
- Fixed: the Anabul and Komunitas floating buttons shared one hero tag, which broke page transitions from the Anabul tab.
- Verified: pgTAP 761/761 (90 new in `flash.test.sql`), flutter test 143/143 (13 new in `flash_profile_test.dart`), flutter analyze 0 errors/warnings. Previews `tool/preview/15_*.png` to `21_*.png`.

## 0.6.6-dev (2026-12-13) — pilihan bahasa Indonesia / English
- **Every screen can be shown in Bahasa Indonesia or English, chosen by the user** (Pak D's request 2026-12-13: "tulisan di setiap keterangan, gunakan antara bahasa indonesia atau bahasa inggris, tergantung pengguna mau pilih yang mana"). Where to switch: the "ID/EN" button on the sign-in screen and in the demo, and **Menu → Bahasa / Language** after signing in. The choice is saved on the device (`shared_preferences`); on first start the app follows the phone language (English phone → English, anything else → Indonesian). Switching applies at once, without losing the open screen.
- The old mixed labels such as "Masuk / Sign in" or "Simpan profil / Save profile" are now shown in one language only. The lost-pet screens from 0.6.5 (#10) are translated too, including the WhatsApp share text. Species are shown translated everywhere (Anjing/Dog, Kucing/Cat…), also in the signed-in app, which used to show the English database value.
- How it works for developers: UI texts stay written in Indonesian in the code and are wrapped in `tr('…')` (`lib/l10n/language.dart`); placeholders use `{0}`, `{1}` (`tr('{0} anggota', [n])`). English lives in `lib/l10n/strings_en.dart`, keyed by the Indonesian text. A text without an English entry falls back to Indonesian, and `test/l10n_test.dart` fails until one is added, so new screens (profile/Flash) only need `tr()` + one line in the table.
- Not translated yet: the policy documents themselves (Privacy Policy, Terms etc. stay Indonesian; their titles are translated), and server error messages written in the database. Reasons for reporting a community message are still sent to moderators in Indonesian.
- Verified: flutter test 130/130 (9 new in `l10n_test.dart`: every one of the 575 texts has an English entry, same placeholders, switching on the sign-in screen, the home menu and the demo, saved choice), flutter analyze 0 errors/warnings.
## 0.6.5-dev (2026-12-13) — lost-pet announcements ("Pengumuman pet hilang")
- **Beranda card "Pet hilang"**: shows how many announcements are near you or from friends ("2 pet hilang di sekitar Anda / dari teman"), or your own active announcement and its number of sightings. Opens the new "Pet hilang" screen.
- **Announce a lost pet** ("Umumkan pet hilang"): pick one of your pets, a photo (re-encoded, EXIF/GPS removed), tap the map or use "Pakai lokasi saya sekarang" for where it was last seen, area name, date/time, description, and only if switched on a WhatsApp/phone number. Max 3 active announcements per account, one per pet, 5 new per day; active 30 days, "Perpanjang 30 hari" extends.
- **Who sees it:** signed-in users within ±10 km (using "Cari di sekitar lokasi saya" — device location sent once, rounded to ~1 km by the server, not stored — or their shared map area) and your friends at any distance; never blocked users.
- **Location privacy (same spirit as 013):** the last-seen spot is stored as the centre of a ~220 m cell and shown as a ±250 m area, never a point; the owner's shared map position is never used or revealed; distances rounded up to 0.5 km. The form warns not to mark the home itself.
- **Helping:** "Saya melihatnya" sends a note, optionally your location (rounded ~100 m) and WhatsApp number, to the owner only; WhatsApp/Telepon buttons when the owner shared a number; "Bagikan" shares a poster text (no coordinates) via WhatsApp/email/copy; scam warning ("jangan transfer uang sebelum bertemu").
- **Owner:** list of sightings (with "Lihat area" and WhatsApp/telepon), "Sudah ditemukan" (disappears for others at once), edit texts/number, close, delete. Found/closed/expired announcements are deleted after 30 days.
- **Moderation:** "Laporkan" (palsu/penipuan, bukan hewan peliharaan, spam, lainnya); hidden after 3 different trusted reporters until an admin reviews (docs/ADMIN_LOST_PETS.md).
- Migration `016_lost_pets.sql` (run after 015; order with 017 does not matter: whichever runs second installs the kata-kasar triggers on `lost_pet_alerts` area_text/description and `lost_pet_sightings` note) (also in `setup_all.sql`): tables `lost_pet_alerts`, `lost_pet_sightings`, `lost_pet_reports` (RLS on, no client policies), private bucket `lost-pets` (JPEG, 3 MB), RPCs `create/update/resolve/extend/delete_lost_pet_alert`, `lost_pets_near`, `lost_pet_alert`, `add_lost_pet_sighting`, `lost_pet_sightings`, `report_lost_pet_alert`, `my_orphan_lost_media`; settings `lost_*`. Storage uploads limited like 015 (`lost_pending_max` 3, `lost_uploads_per_hour` 6); auto-hide counts only trusted reporters (015 rule).
- Policies v1.2: Privacy Policy (what an announcement contains, who sees it, retention) and Community Guidelines (honest announcements, no ransom/scams).
- No push notifications yet (the app has none); nearby users see the Beranda card when they open the app.
- Verified: pgTAP 671/671 (99 new in `lost_pets.test.sql`), flutter test 121/121 (12 new in `lost_pets_test.dart`), flutter analyze 0 errors/warnings.

## 0.6.4-dev (2026-12-12) — kata kasar ditolak (offensive words blocked)
- **Names and public text with offensive words are refused by the server** (Pak D's request 2026-12-12: "larang keyword yang kasar, terutama untuk pembuatan nama"). New trigger `tolak_kata_kasar` on 11 tables: names = profile name, pet name/breed/registered name/sire/dam, community name, merchant name, merchant application business name, promo and campaign titles; public text = profile and pet bio, pet colour/temperament/titles, posts, community messages, Anabul captions and comments, community/merchant/application/promo/campaign descriptions. Only changed columns are checked, so old rows can still be edited. Message: "Nama/Teks mengandung kata kasar atau tidak pantas. Silakan ganti."
- **Word list** (`tool/kata_kasar/daftar.json`, shared with Good Deeds and Warga Siaga): Indonesian, regional (Jawa, Sunda, Betawi, Medan/Batak, Manado, Makassar, Minang, Melayu) and English, plus leetspeak (anj1ng, a5u, k0nt0l), repeated letters (bangsaaat) and dots/spaces between letters (k.o.n.t.o.l, k o n t o l). Short words that occur inside normal words are matched only as whole words (tai/pantai, asu/asuransi, shit/Shih Tzu). Animal words (anjing, babi, monyet, kirik) are **not** blocked in Kumpaw because they are normal in a pet app; only insults such as "dasar anjing" are. Direct messages, report reasons and booking notes are deliberately not filtered.
- The app checks the same pattern before sending (`lib/services/kata_kasar.dart`), so the user sees the message at once and an Anabul photo/video is not uploaded when its caption would be refused.
- Adding words: edit `tool/kata_kasar/daftar.json`, run `python3 tool/kata_kasar/generate.py --out tool/kata_kasar/pola.json` (it runs the built-in false-positive tests) and `python3 tool/kata_kasar/emit.py . 0NN_kata_kasar_vN.sql`, then run the new migration.
- Migration `017_kata_kasar.sql` (also in `setup_all.sql`; 016 is the lost-pets PR): `public.mengandung_kata_kasar(text, mode)`, `private.tolak_kata_kasar()`. When 016 (lost pets) already exists, 017 also guards `lost_pet_alerts` (area, description) and `lost_pet_sightings` (note); run 016 before 017.
- Verified: pgTAP 572/572 (80 new in `kata_kasar.test.sql`), flutter test 109/109 (3 new), flutter analyze 0 errors/warnings.

## 0.6.2-dev (2026-12-12) — upload limits, fairer reports (QA 2026-12-12)
- **Storage can no longer be filled by direct uploads (QA High).** Files could be uploaded to the `pet-posts` bucket without creating a post, with no limit (60 x 20 MB = 1.2 GB passed, above the 1 GB Free plan). The storage upload policy now checks: at most 6 files per account not yet attached to a post, 30 uploads per hour, and the account (150 MB) and project (700 MB) budgets counting every file in the bucket. `create_pet_post` counts leftovers too. New Edge Function `cleanup-post-media` deletes leftovers older than a day (deploy + daily Cron steps in `docs/ADMIN_PET_POSTS.md`).
- **Two fake accounts can no longer hide a post (QA Medium).** Only trusted reporters (account at least 7 days old with at least one pet) count towards automatic hiding: 3 for spam / other / not a pet, 2 for animal cruelty / nudity. All reports still reach the admin queue, which now shows `trusted_reports`. Community guidelines updated.
- Profile header: the friend count is shown only to people who may see the profile.
- Upload screen: a placeholder shows where the photo/video will appear; the pet picker says "Mochi (Kucing)" instead of "(Cat)".
- Migration `015_post_upload_limits.sql` (also in `setup_all.sql`): settings `post_pending_max`, `post_uploads_per_hour`, `report_trust_min_days`, `report_trust_require_pet`, `report_hide_count_low`, `report_hide_count_high`; `private.can_upload_post_media`, `private.post_bucket_bytes`, `private.trusted_reporter`; RPC `admin_orphan_post_media` (service role).
- Verified: pgTAP 492/492 (28 new in `post_upload_limits.test.sql`, including both QA reproductions), flutter test 106/106, flutter analyze 0 errors/warnings.

## 0.6.1-dev (2026-12-11) — pet photo & video profiles ("Anabul")
- **New tab "Anabul"** (between Beranda and Teman): "Kabar teman" shows friends' posts and your own, newest first; "Jelajah" shows public posts of all users; "Profil saya" shows your profile Instagram-style (avatar, name, bio, a row of your pets, counts of posts / likes / friends, 3-column grid). Big "Unggah" button.
- **Upload photo or video** of one of your pets. Every post must be tagged with one of your own pets (pets only). Photos are re-encoded to max 1280 px with all EXIF (incl. GPS) removed. Videos: MP4/MOV, max 30 s and 20 MB; on Android/iOS they are compressed to ~960x540 first (video_compress) and a cover image is made; on the web the file is used as is. Location, phone model and date boxes in the video file (udta/meta/uuid) are blanked before upload (pure Dart, works on web too). Optional caption (500).
- **Post page:** photo (pinch to zoom) or video (tap to play/pause, loops; videos never autoplay in the feed, to save data), like, comments (300 chars; author or post owner can delete), owner can edit the caption or delete; others can **Laporkan** (Bukan hewan peliharaan, Penyiksaan hewan, Pornografi, Kekerasan, Spam, Lainnya) or block the owner. Other owners' profiles show the same grid.
- **Who can see (per post, Pak D's choice 2026-12-11):** "Teman" (default) = the people who can see the owner's profile today (friends, pending requests, strangers under the 100 m map rule with k = 3); "Publik" = every signed-in Kumpaw user, listed in the new **Jelajah** tab (public posts of everyone, newest first, 240 loads/hour) and on the owner's profile even for non-friends (who then see only the public posts). Switch on upload ("Publik") or later from the post menu ("Jadikan publik" / "Jadikan hanya teman"). Never blocked users; not on the open web. Public posts are hidden after 2 reports instead of 3.
- **Moderation:** posts reported by 3 different users (2 for animal cruelty or nudity) are hidden automatically until an admin reviews them (owner sees "Disembunyikan (ditinjau)"). Admin guide: docs/ADMIN_PET_POSTS.md.
- **Storage limits for the Supabase Free plan:** private bucket `pet-posts` (20 MB per file, JPEG/MP4/MOV). The server reads the real file size/type from storage metadata, and enforces 20 posts/day, 5 videos/day, 150 MB per account and a 700 MB project-wide budget (settings in `private.settings`). Leftover files from cancelled uploads are removed when the tab opens; account deletion removes all post files.
- Migration `014_pet_posts.sql` (also in `setup_all.sql`). Policies v1.1: Privacy Policy (photos/videos, who sees them, retention) and Community Guidelines ("khusus hewan peliharaan", how to report).
- Verified: pgTAP 462/462 (113 new in `pet_posts.test.sql`), flutter test 106/106 (16 new in `pet_posts_test.dart`), flutter analyze 0 errors/warnings.

## 0.5.10-dev (2026-12-11) — map privacy, document cleanup, colours (QA 2026-12-10)
- **Fake locations can no longer pinpoint one person (QA High).** The stranger group ("Kelompok di sekitar") is shown only when at least 3 other people share within ~100 m; with fewer, nobody is listed and stranger profiles stay closed. A new share more than 5 km from the previous one is refused for 60 minutes, also after hiding (the last position is kept privately and deleted with the account). A refused share does not use up the daily quota. The app explains an empty group, and the share dialog now shows a prominent "Jangan berbagi dari rumah" warning. Privacy Policy updated.
- **Leftover merchant documents removed automatically (QA Medium).** Opening the Layanan tab removes the user's own KTP/akta files that are no longer attached to an application (uploaded but not submitted, failed delete, purged after 12 months). The admin view `private.merchant_docs_orphans` remains for users who never return.
- **Colours (WCAG AA):** buttons, links and the FAB use the deeper coral `#BF4434` (white text 5.1:1; was `#EF6F5E` at 2.96:1). "Segera hadir" is a neutral label (`#8C4A2F` on `#FFF1E6`, 6:1) under the description instead of a coral pill that looked like a button. "Gabung" on community rows is an outline button. Small text 12 → 13 pt. The community search hint is shorter so it is no longer cut off.
- Migration `013_map_privacy.sql` (also in `setup_all.sql`): settings `stranger_min_group` (3), `max_jump_km` (5), `jump_window_minutes` (60); `private.publish_trail`; `private.strangers_around`; new `publish_discovery`, `nearby_group`, `private.can_view`; RPC `my_orphan_merchant_documents`.
- Verified: pgTAP 349/349 (19 new in `map_privacy.test.sql`, including the QA reproduction), flutter test 90/90, flutter analyze 0 errors/warnings.

## 0.5.9-dev (2026-12-10) — simpler map controls, "ke lokasi saya", faster tiles
- The "Bagikan area & cari", "Perbarui area", "Sembunyikan" and "Cari ulang" buttons are replaced by one switch, "Terlihat oleh orang sekitar & teman" (same consent dialog; off = hide). The map refreshes by itself when the switch is turned on, when the app reopens while sharing, and when the animal filter changes.
- Round "Ke lokasi saya" button on the map: centres on your own 10 m area (asks for location first if it is not shown yet). Showing your own location stays device-only and separate from sharing.
- Faster map: on the web the map loads normal-resolution CARTO tiles instead of @2x (a quarter of the data) and loads only visible tiles first.
- No database change. Verified: flutter test 88/88, analyze clean.

## 0.5.8-dev (2026-12-10) — invite card, community form on tablets, edit communities, demo merchants
- **Undang teman card:** the text no longer turns vertical. The theme's full-width button was placed in the ListTile trailing slot and squeezed the title; the button now sits under the text.
- **Create community on tablets:** the form is a full page (centred, max 560 px, scrolls with the keyboard open) instead of a dialog, and server errors such as the daily limit (3 new communities per 24 h) appear inside the form instead of the top of the list.
- **Edit communities:** the owner can change the name and description from "Info komunitas" > "Ubah nama & deskripsi"; the chat header updates. New RPC `update_community` (owner only, same rules as create, unique name, 20 edits/day).
- **Demo merchants:** 15 fictional businesses (5 dokter hewan, 5 pet shop, 5 grooming) around Jakarta, verified, on the map and in category search. Tapping opens a business card (category, description, address, distance, phone, "Rute" to Google Maps; "Telepon" for real merchants). Demo rows carry `is_demo`, show a "Contoh (data demo)" badge, cannot be called or booked, and are removed with `delete from public.merchants where is_demo;`. Merchants now also load on the map without sharing your area.
- Migration `012_demo_merchants_community_edit.sql` (also in `setup_all.sql`): `merchants.is_demo`, owner optional only for demo rows, `map_merchants` returns `is_demo` and also searches the address.
- Verified: pgTAP 330/330 (21 new; an earlier version of this note said 365, which was a miscount), flutter test 86/86, flutter analyze 0 errors/warnings.

## 0.5.7-dev (2026-12-10) — grey map on first load, second attempt
- Live check of 0.5.6: all CARTO tiles returned HTTP 200 but were not painted until the page layout above the map changed (e.g. after a search). The map now re-lays itself out (invisible 0.01 px change) and nudges the camera once a second for the first 15 seconds after it is ready.
- Not reproducible with the local tile server (sandbox cannot reach CARTO); confirmed on the live site instead. Verified: flutter test 83/83, analyze clean.

## 0.5.6-dev (2026-12-10) — map fixes after the 0.5.5 live check
- Map no longer stays a grey grid on first load: once the map is ready it nudges the camera and rebuilds; tiles that failed to load are requested again (up to 3 times).
- The result of a map search ("Belum ada dokter hewan terverifikasi… Merchant segera hadir" or "N … ditemukan") now shows right under the search box instead of the top of the page.
- No database change. Verified: flutter test 83/83, analyze clean; the local tile-server check could not reproduce the grey grid, so the fix is confirmed on the live site.

## 0.5.5-dev (2026-12-10) — map: strangers within 100 m, friends and merchants at any distance, map search
- **Strangers only within ~100 m:** other users are detected only when they are within about 100 m, and are shown as one group around the viewer ("Kelompok di sekitar saya", one circle with a count) — never as individual points. Profiles/photos of strangers are viewable under the same 100 m rule. The 1-50 km radius slider is gone. Older app versions calling `nearby_pets` get the same 100 m group.
- **Friends at any distance:** accepted friends who share their area appear on the map at a ~50 m approximate position, wherever they are (both must be sharing; blocks respected). Friends are not repeated in the stranger group.
- **Merchants at any distance + search:** search box "Cari di peta, mis. dokter hewan" and chips (Semua, Teman saya, Dokter hewan, Grooming, Pet shop, Pet hotel, Pelatihan, Kafe, Lainnya). Picking or typing a category shows only that category on the map (e.g. "dokter hewan" shows vets only); other text searches merchant name or city. Only verified merchants are shown; while none are verified the app says "Merchant segera hadir".
- **Own location:** shown as an area with a 10 m radius (no exact point), device only, zooms to street level.
- Sharing now sends a ~55 m grid centre (was ~1 km); it is stored in a private table and never shown to strangers. Share dialog and Privacy Policy updated.
- Migration `011_map_radius.sql` (also in `setup_all.sql`): `private.discovery_positions`, `publish_discovery` stores the fine position, new RPCs `nearby_group`, `friends_on_map`, `map_merchants`, `nearby_pets` limited to the group, `private.can_view` uses the 100 m rule; settings `stranger_radius_m` (100), `max_map_merchants`, `max_friends_on_map`. Users who shared before the update must share again to be detected.
- Verified: pgTAP 344/344 (35 new in `map_radius.test.sql`, old discovery tests rewritten for the 100 m rule), flutter test 83/83, flutter analyze 0 errors/warnings.

## 0.5.4-dev (2026-12-10) — invite friends, share communities, map fix
- **Undang teman:** card on the Teman tab and "Undang teman" in the Home menu open a share sheet: WhatsApp (wa.me link with the invitation text), email (mailto with subject and body) or copy the message. The sender picks the recipient in their own app; Kumpaw reads no contacts. If WhatsApp/email cannot open, the message is copied instead. Link: `INVITE_URL` (default https://kumpaw.pages.dev).
- **Share a community:** after creating a community a "Komunitas dibuat!" dialog offers "Bagikan"; the community chat header has a share button. The message names the community and tells the friend to search it in the Komunitas tab.
- **Map fix (web):** tiles were downloaded but stayed invisible over the grey placeholder grid because the tile fade-in never finished; tiles now show instantly. Attribution no longer shows "©" twice. Optional `MAP_TILE_URL` for a custom tile server.
- New dependency `url_launcher`.
- Verified: pgTAP 304/304 (no SQL change), flutter test 79/79, flutter analyze 0 errors/warnings; map rendering checked in headless Chrome with a local tile server.

## 0.5.3-dev (2026-12-10) — simple map, own location opt-in, KTP/akta on the merchant form
- **Simple map style:** CARTO Voyager tiles (OpenStreetMap data; roads, street names and landmarks, no terrain), sharper on high-density screens, zoom up to 16. Needs a free CARTO key in `config/connected.json` as `MAP_TILE_KEY`; without a key the app falls back to standard OSM tiles.
- **"Tampilkan lokasi saya (perkiraan)":** opt-in switch above the map (default off, confirmation dialog). The position is read on the device, rounded to ~100 m (0.001°) and drawn as a 100 m circle on the user's own map only. It is never sent to the server. What other users see is unchanged (shared area ~1 km, k-anonymity).
- **Merchant form:** applicant type (Perorangan / Badan usaha) and a required identity document: KTP for individuals, akta pendirian for companies (JPG/PNG/PDF, max 5 MB; photos re-encoded without EXIF/GPS). Upload goes to the private bucket `merchant-docs` (own folder only, no swapping); the application is rejected unless the file exists in the applicant's folder. Withdrawal and account deletion remove the file. Privacy notice, consent text and Privacy Policy updated.
- Migration `010_merchant_documents.sql` (also in `setup_all.sql`): bucket + storage policies, new columns, new `submit_merchant_application` signature (old one dropped), `withdraw_merchant_application` returns the file path, `private.merchant_docs_orphans` for the monthly admin cleanup (docs/ADMIN_MERCHANT_APPLICATIONS.md).
- New dependency `file_picker` (documents incl. PDF).
- CARTO key (free commercial tier, account goodsamaritanscompany@gmail.com) set in `config/connected.json`. Owner step: run `010_merchant_documents.sql` in the SQL Editor together with the web deploy.
- Verified: pgTAP 304/304, flutter test 76/76, flutter analyze 0 errors/warnings.

## 0.5.2-dev (2026-12-10) — merchants "coming soon" and merchant pre-registration
- **Layanan tab:** while the merchant directory is closed, the tab shows "Merchant Kumpaw segera hadir" and nine categories, each marked "Segera hadir": Dokter hewan & klinik, Grooming, Pet shop, Pet hotel & penitipan, Pet sitter & dog walker, Pelatihan, Kafe ramah hewan, Pet taxi & transportasi, Layanan lainnya. Search, promos and booking are hidden (code kept; build with `--dart-define=MERCHANTS_LIVE=true` to open them).
- **Merchant form ("Daftarkan usaha Anda"):** business name, categories (several allowed), short description, Instagram/website, city, kecamatan/area, address, contact person, WhatsApp/phone, email. Validated on the phone and on the server. Short privacy notice (controller, data, purpose, access, 12-month retention, rights) and two unticked boxes (authorised to represent the business; consent per UU PDP). "Pendaftaran usaha saya" shows the status and lets the applicant withdraw (deletes the data).
- Migration `009_merchant_applications.sql` (also appended to `setup_all.sql`): table `merchant_applications` with RLS. Only `submit_merchant_application` can insert (signed-in users, 3 per day, 5 open per account, consent version logged in `private.consent_log`); applicants read only status columns of their own rows; administrators read everything in the Supabase Table Editor and set status with `private.admin_set_application_status(id, status, note)`. Rows are purged 12 months after the last update and deleted with the account.
- Privacy policy: merchant form data, purpose, access and retention added.
- Owner step: run `009_merchant_applications.sql` in the Supabase SQL Editor **before** this version reaches users.
- Verified: pgTAP 286/286 (30 new), flutter test 71/71 (7 new), flutter analyze 0 errors/warnings, previews `tool/preview/8-10_*.png`.

## 0.5.1-dev (2026-12-10) — QA fixes and published policies
Fixes every finding of the QA report of 2026-12-10.

- **Community moderation (H1):** removing a member now also bans them (`community_bans`), so they cannot rejoin or read the chat; the owner can lift a ban. New "Info komunitas" screen (ⓘ in the chat header) with the member list, "Keluarkan" for owners, and leave/delete moved there from the header.
- **Forgot password (H2):** "Lupa kata sandi?" on the login screen sends a reset email; the link opens a "Kata sandi baru" screen. "Ubah kata sandi" in the Home menu. Show/hide password button.
- **Signing key (H3):** the public alpha keystore is removed and retired. CI signs with the `ALPHA_KEYSTORE_B64` repository secret. Testers must uninstall the old alpha once.
- **Policies (M1):** six policies in Indonesian (privacy per UU PDP, terms, community guidelines, merchant terms, promotions & sponsorship, payments/cancellation/refund). Source `legal/*.md`, built by `tool/build_legal.py` into the app (offline viewer) and the web (`/legal/`). Links: login footer, consent checkbox for registration, Home menu "Kebijakan & privasi", quiet footer on Home, Layanan list, merchant registration.
- **Chat (M2, M3):** deleted community messages disappear for everyone in real time (`community_post_deletions` feed); community and private chats open at the newest message and show send times ("Kemarin 21.00"); private messages show "Dibaca".
- **Friend search (M4):** searching one email/phone uses `find_contact` with its own limit (30/day) instead of the contact-sync limit (10/day).
- **Photos (M5):** signed photo URLs are cached for 50 minutes, so photos no longer reload or flicker on every rebuild.
- **Delete account (M6):** photo folders are deleted page by page (no 100-file limit).
- **Low:** staff/brand names blocked for display and community names (L1); community names unique ignoring repeated spaces (L2); report reason picker (L3); honest wording in the contact consent dialog (L4); communities pass to the longest-standing member when the owner deletes their account (L5).
- Migration `008_qa_fixes.sql` (also appended to `setup_all.sql`). Owner step: run `008_qa_fixes.sql` in the Supabase SQL Editor **before** this version reaches users.
- Verified: pgTAP 230/230 (36 new), flutter test 64/64 (12 new), flutter analyze 0 errors/warnings, policy build check, previews in `tool/preview/`.

## 0.5.0-dev (2026-12-09) — cuter look, find friends, communities
- New friendly design: rounded fonts Nunito (body) and Fredoka (titles), bundled in the app (SIL OFL); pastel palette (coral, teal, cream, peach, mint), rounded cards, pill buttons. Theme in `lib/theme.dart`.
- Find friends: opt-in "Sambungkan kontak" (consent dialog; phone contacts are normalised and SHA-256 hashed on the device, only hashes are sent, nothing from the address book is stored; matches kept 24 h), search by email/phone, and a "Teman bisa menemukan saya" switch (default off). Only verified emails/phones of discoverable, non-blocked users match. Phone matching needs phone verification (roadmap 0.7).
- Communities: create (unique name), search, join/leave, group chat with realtime, delete/report messages, owner can delete or remove members; blocked users' messages hidden. New tab "Komunitas"; bottom bar now Beranda / Teman / Komunitas / Layanan.
- Migration `007_contacts_communities.sql` with rate limits; pgTAP 194/194, flutter test 52/52.
- Android READ_CONTACTS and iOS contacts usage text added by bootstrap.sh.

## 0.4.8-dev (2026-12-09) — Facebook sign-in switched on
- `OAUTH_PROVIDERS=google,facebook`: "Masuk dengan Facebook" button added on APK and web (provider enabled in Supabase by the product owner). Apple still deferred.

## 0.4.7-dev (2026-12-09) — Google sign-in switched on
- `OAUTH_PROVIDERS=google` in config/connected.json: "Lanjutkan dengan Google" button on APK and web (Google provider enabled in Supabase by the product owner). Facebook stays hidden until configured; Apple deferred.
- Cloudflare Pages web zip built with CanvasKit from Google's CDN (small upload).

## 0.4.6-dev (2026-12-09) — smaller APK
- CI now publishes release-mode APKs split per CPU type (arm64 for most phones, arm32 for very old ones) instead of a ~169 MB universal debug APK.
- Stable alpha test signing key (`android-signing/`, Android debug credentials, not for Play) so each build installs as an update. Builds up to build-6 were signed with a random key per run; one uninstall is needed when moving to this build.

## 0.4.5-dev (2026-12-09) — Kumpaw logo, app icons and launch screen
- New Kumpaw logo (steamed bun with a pug and a British Shorthair facing off; teal `#46BCC0`, red ribbon wordmark). Sources and exports in `branding/` (see branding/README.md).
- Android: launcher icons mdpi–xxxhdpi (square, round, adaptive with monochrome) and a launch screen (teal background + logo). iOS: full AppIcon set (incl. 1024 App Store) and LaunchImage. Applied by `scripts/bootstrap.sh`/`.ps1` on every run, so they survive regenerating the native folders.
- In-app: logo replaces the paw icon in the demo app bar, onboarding and the connected login screen (`assets/branding/kumpaw_logo.png`, 1x/2x/3x).
- Web version: bootstrap now also generates `web/` and applies `branding/web/` (Kumpaw title, favicon, PWA icons/manifest, teal loading screen). New workflow `web-pages.yml` builds the web app on pull requests and deploys it to GitHub Pages (https://deepsdog.github.io/pet-app-alpha/) on push to main; connected mode via config/connected.json.
- Google Play listing assets (icon 512, feature graphic 1024×500) included for manual upload.
- CI: the Android APK workflow now also runs on pull requests to main (analyze, test, debug APK as an artifact; no release).
- Verified with Flutter 3.50.2: bootstrap places icons/launch files correctly, flutter analyze 0 errors/warnings, flutter test 43/43. APK build not run locally (Android SDK unavailable in the sandbox); the PR workflow builds it. `flutter build web` succeeds and the login screen renders with the new logo in Chromium.
- Owner step for web login: add the Pages URL to Supabase Auth → URL Configuration (Site URL / Redirect URLs).

## 0.4.4-dev (2026-12-09) — map on Android and web (OpenStreetMap)
- Replaced Google Maps (needed API key + billing) with flutter_map + OpenStreetMap tiles: no key, works on APK and web. Map is on by default (`MAPS_ENABLED`, default true).
- Privacy unchanged: only server-snapped cell centres are drawn, as ~700 m circles with a pet count; zoom capped at 15; tap shows pet names/species in that area; nothing for hidden users; k-anonymity still enforced server-side.
- Fixed: generated Android manifest lacked INTERNET and ACCESS_COARSE_LOCATION (location sharing would fail on build-4); iOS location/photo/camera usage texts added. bootstrap.sh adds them idempotently.
- OSM tile policy: acceptable for closed alpha; switch to a tile provider (e.g. MapTiler/Stadia free tier) before public launch.
- Verified: flutter test 43/43, analyze 0 errors/warnings. Not verified on device.

## 0.4.3-dev (2026-12-09) — social login (Google, Facebook, Apple)
- Login screen: "Continue with Google/Facebook/Apple" via Supabase OAuth; buttons appear only for providers listed in the `OAUTH_PROVIDERS` define (config/connected.json), so disabled providers are never shown.
- Mobile callback deep link `com.qodetech.kumpaw://login-callback` (Android intent filter and iOS URL scheme added by scripts/bootstrap.sh, idempotent). Web returns to the site URL.
- `docs/SETUP_SOCIAL_LOGIN_ID.md`: owner steps for Google Cloud, Meta and Apple (Apple Developer Program is paid).
- Verified: flutter test 42/42, analyze 0 errors/warnings, bootstrap generates valid manifest/plist.
- Not verified: real OAuth round-trips (providers not yet configured; sandbox cannot reach Supabase).

## 0.4.2-dev (2026-12-09) — Kumpaw display name, real-backend readiness
- Display name changed to "Kumpaw" in the app (demo and connected), Android launcher label and iOS display name (set by scripts/bootstrap.sh/.ps1). Product owner approved the identifier change on 2026-12-09: Dart package `kumpaw`, Android application ID and iOS bundle ID `com.qodetech.kumpaw` (generated by bootstrap with `--org com.qodetech --project-name kumpaw`).
- Connected mode now uses the same theme and Indonesian locale as demo mode.
- `supabase/setup_all.sql`: migrations 001–006 in one file for the Supabase SQL Editor on a new, empty project.
- `docs/SETUP_SUPABASE_ID.md`: step-by-step setup guide (Indonesian) for the product owner.
- CI: fixed empty mode in the APK file name; passes optional `AUTH_REDIRECT_URL` secret.
- Verified: flutter test 40/40, analyze 0 errors/warnings, setup_all.sql applied to an empty database then pgTAP 152/152.
- Not verified: hosted Supabase, devices.

## 0.4.1-dev (2026-12-08) — monetisation foundations
Approved model: users free, businesses pay (docs/ROADMAP.md M1–M5, docs/MONETISATION.md).

- `006_merchants_monetisation.sql`: merchants with verification; verified-only `nearby_merchants` with featured flag; promos with opt-in consent (default off, logged, withdrawable) and only for users sharing an area; bookings with server-side commission; premium subscriptions, sponsored campaigns and affiliate partners (administrator-managed). Clients cannot verify, feature, mark paid or grant premium.
- pgTAP `merchants.test.sql` (41 tests).
- App: new "Layanan" tab — nearby services (snapped position), "Sponsored" label, merchant detail and booking request, booking list (cancel; merchant confirm with price/decline), business registration with Merchant Terms checkbox, promo consent switch, premium "coming soon", policy links (placeholders via `LEGAL_BASE_URL`).
- Payment stub only: `PaymentsNotEnabled` and a 501 `payment-webhook` Edge Function skeleton. No gateway, no keys.
- Verified: flutter analyze 0 errors/warnings (8 deprecation infos), flutter test 40/40, migrations 001–006 apply and re-run cleanly, pgTAP 152/152.
- Not verified: hosted Supabase, devices, any payment flow.

## 0.4.0-dev (2026-12-08) — first v1 features
Product owner approved the feature roadmap (docs/ROADMAP.md) on 2026-12-08. App name decision "Kumpaw" is recorded, but identifiers stay unchanged until the trademark filing and an explicit go-ahead.

### Backend
- `004_social.sql`: owner bio and photo; pet showcase (bio, photo); private `pet-media` storage bucket (JPEG/PNG/WebP, 5 MB) with owner-only writes and reads limited to friends or nearby sharers; friend requests (`request_connection`, `respond_connection`, `remove_connection`, `my_connections`, declines are not revealed); 1:1 chat for accepted friends only (`send_message`, `mark_read`, 300 messages/hour, Realtime); blocking ends friendships, chat and profile/photo access (history kept as evidence).
- `005_pet_details.sql`: detailed pet profile — registered (stamboom) name, registry, registration number, sex, birth date, colour/markings, microchip number, sire, dam, neutered, weight, temperament, titles. Microchip and registration numbers are hidden from other users unless the owner turns them on per pet.
- pgTAP: `social.test.sql` (42 tests), `pet_details.test.sql` (13 tests); `privacy_security.test.sql` (56) still passes.

### App
- Two tabs: Beranda/Home (profile, pets, discovery) and Teman & Chat (requests, friends, unread counts, chat).
- Owner profile screen with pet showcase cards and pedigree details; add friend / accept / chat actions.
- Pet editor: photo upload, short bio, detailed profile form with date picker and privacy switches (default off).
- Photos are re-encoded on the device: orientation applied, max 1280 px, ALL metadata including GPS removed before upload.
- Fixed layout overflows on narrow phones found by tests.
- New dependencies: image 4.13.1, image_picker 1.2.4.

### Verified (2026-12-08, Flutter 3.50.2, PostgreSQL 16.16 + PostGIS 3.4.2 Supabase simulation)
- `flutter analyze`: 0 errors, 0 warnings, 7 infos (Flutter `material.dart` deprecation only).
- `flutter test`: 32/32. Migrations 001–005 apply cleanly and re-run cleanly. pgTAP 111/111.

### Not verified
- Hosted Supabase (Storage upload/signed URLs, Realtime delivery, auth), Android/iOS builds, image picker on devices.

## 0.3.0-dev (2026-12-08) — security and privacy hardening (closed-alpha candidate)
Based on the Alpha 0.2.0 audit (findings D1–D16). No package, repository or database identifier was renamed.

### Backend (`supabase/migrations/003_hardening.sql`, run after 001 and 002)
- `nearby_pets(radius_km, species_filter)` replaces `nearby_pets(lat, lng, radius_km)`. The search centre is the caller's own shared cell, chosen by the server; users must share their approximate area to search (D1).
- k-anonymity: a ~1 km cell is shown only when it holds at least k other owners (default 3); otherwise owners fall back to the ~5.5 km parent cell, or are hidden (D2).
- Results ordered by distance, nearest 50 owners; max 10 pets per owner; species filter (D3).
- Rate limits: 10 area shares/day, 120 searches/hour, 50 blocks/day, 20 reports/day (D4). Limits live in `private.settings`.
- Expired areas deleted (on every share and every 15 minutes when pg_cron is enabled); `my_discovery_status()` returns visibility and expiry (D5, D7).
- `delete_my_account()`, `report_user()`, `block_user()` (no account-existence oracle); direct writes to blocks, reports and visibility revoked (D6, D15).
- Length/character/species constraints on profiles and pets (D8).
- Restrictive policies and checks reject Supabase anonymous sign-in sessions.
- `supabase/config.toml`: anonymous sign-ins off, 10-character passwords with mixed case and digits (D10).
- 56 pgTAP tests in `supabase/tests/privacy_security.test.sql` (D13).

### App
- Precise GPS is snapped to the cell centre on the device; low accuracy, foreground only (D9).
- Visibility shows the real expiry; sign-out hides the shared area first (D5, D7).
- Report, block via RPC, account deletion with confirmation, species filter, grouped map markers (D6, D16).
- Optional `AUTH_REDIRECT_URL` define for email confirmation links (D10).
- Demo mode now defaults to invisible.
- `.gitignore` for local config and keys (D11).
- Dependencies: supabase_flutter 2.18.4, google_maps_flutter 2.20.1, geolocator 14.2.0, flutter_lints 6.0.0; `pubspec.lock` committed. Requires Flutter >= 3.47 / Dart >= 3.14 (D12).
- Connected screens depend on a `Backend` interface; 13 new tests (18 total).

### Verified (2026-12-08, Linux, Flutter 3.50.2, PostgreSQL 16.16 + PostGIS 3.4.2)
- `flutter analyze`: 0 errors, 0 warnings, 6 infos (Flutter's `material.dart` → `material_ui` deprecation).
- `flutter test`: 18/18 passed. `dart format --set-exit-if-changed`: clean.
- Migrations 001 → 002 → 003 apply cleanly; 003 re-runs cleanly; pgTAP 56/56 passed.
- Database tests ran against a local Supabase-like simulation, not hosted Supabase.

### Not verified
- Android/iOS builds, Google Maps, device GPS, hosted Supabase Auth/email, `delete_my_account` on hosted Supabase (auth.users permissions), pg_cron scheduling.

## 0.2.0 — connected alpha (original delivery, unchanged in git history)
