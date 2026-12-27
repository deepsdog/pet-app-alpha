# Deploy Supabase otomatis (tanpa komputer)

Workflow `.github/workflows/supabase-deploy.yml` menjalankan migration database dan
men-deploy Edge Function `cleanup-post-media` ke project produksi
`betqztaxtkyzuxjurljy` langsung dari GitHub. Semua langkah bisa dilakukan dari
tablet atau HP lewat browser.

## Sekali pasang: 2 secret

### 1. Token akun Supabase
1. Buka https://supabase.com/dashboard/account/tokens (login dulu bila diminta).
2. Tekan **Generate new token**, beri nama `github-kumpaw`, pilih masa berlaku
   (mis. 1 tahun), tekan **Generate token**.
3. Salin token (`sbp_...`). Token hanya ditampilkan sekali.

### 2. Password database
Bila masih ingat password database yang dibuat saat membuat project, pakai itu.
Bila lupa:
1. Buka https://supabase.com/dashboard/project/betqztaxtkyzuxjurljy/database/settings
2. Bagian **Database password** > **Reset database password** > **Generate a password**,
   salin, lalu **Reset password**.
   Aman untuk aplikasi: app Kumpaw memakai API key, bukan password ini.

### 3. Simpan di GitHub
1. Buka https://github.com/deepsdog/pet-app-alpha/settings/secrets/actions/new
   (di tablet: bila halaman tidak muncul, pilih "Desktop site" di menu browser).
2. Name `SUPABASE_ACCESS_TOKEN`, Secret = token dari langkah 1, **Add secret**.
3. Ulangi: Name `SUPABASE_DB_PASSWORD`, Secret = password dari langkah 2.
4. Opsional: `CLEANUP_TOKEN` (acak, min. 32 karakter). Bila tidak diisi, workflow
   membuat token acak sendiri setiap deploy.

### 4. Pencabutan akses Apple saat akun dihapus (`apple-revoke`)
1. Buka https://developer.apple.com/account/resources/authkeys/add
2. Nama `Kumpaw Sign in with Apple`, centang **Sign in with Apple** > **Configure** >
   pilih App ID `com.qodetech.kumpaw` > **Save** > **Continue** > **Register**.
3. **Download** file `.p8` (hanya bisa sekali) dan catat **Key ID**. Key App Store
   Connect yang sudah ada tidak bisa dipakai untuk ini.
4. Simpan di GitHub: `APPLE_SIGNIN_KEY_ID` = Key ID, `APPLE_SIGNIN_KEY_P8` = seluruh
   isi file `.p8`. `APPLE_TEAM_ID` sudah ada dari workflow iOS.
5. Jalankan workflow dengan mode **jalankan** agar secret terpasang di fungsi.
   Step **Cek key Sign in with Apple** (juga di mode **cek**) menunjukkan apakah
   Apple menerima key-nya.

Tanpa secret ini akun tetap bisa dihapus; aplikasi memberi tahu pengguna cara
mencabut akses sendiri di pengaturan Apple.

## Menjalankan
1. Buka https://github.com/deepsdog/pet-app-alpha/actions/workflows/supabase-deploy.yml
2. **Run workflow** > mode **cek** > Run. Buka hasilnya: tabel memperlihatkan migration
   mana yang sudah ada dan mana yang akan dijalankan. Database tidak diubah.
3. Bila rencananya benar, **Run workflow** lagi dengan mode **jalankan**.

Sesudah sekali dijalankan dengan mode **jalankan**, setiap merge ke `main` yang
mengubah `supabase/migrations/` atau fungsi `cleanup-post-media` langsung diterapkan.

## Cara kerjanya
- Migration 001-018 dulu dijalankan manual di SQL Editor. Pada run pertama skrip
  `scripts/supabase_migrate.sh` mengecek satu objek penanda dari setiap migration;
  yang penandanya sudah ada hanya **dicatat**, tidak dijalankan ulang.
- Pencatatan di tabel standar `supabase_migrations.schema_migrations` (sama dengan
  Supabase CLI).
- Setiap migration dijalankan dalam satu transaksi. Bila gagal, file itu dibatalkan
  seluruhnya dan migration sesudahnya tidak dijalankan; run ditandai merah.
- Edge Function: deploy dengan `--no-verify-jwt`, secret `CLEANUP_TOKEN` dipasang,
  jadwal pg_cron `kumpaw-cleanup-post-media` setiap hari 03.30 WIB (pg_cron dan
  pg_net diaktifkan bila belum), lalu fungsi dipanggil sekali sebagai uji.
  Job cron lama untuk fungsi yang sama (buatan Dashboard) dihapus agar tidak
  memakai token lama.
- Edge Function `check-post-photo` (foto harus ada hewan, docs/ANIMAL_CHECK.md): dibundel di
  runner dengan Docker karena memuat model gambar, lalu diuji dengan GET (menjalankan model
  sekali), dan dipasang jadwal `kumpaw-check-post-photo` per menit. Tidak perlu secret baru.

## Aturan untuk migration baru
- Nama file `NNN_nama.sql` di `supabase/migrations/`, nomor lebih besar dari yang terakhir.
- **Jangan** jalankan lagi di SQL Editor; biarkan workflow yang menjalankan dan mencatat.
- `supabase/setup_all.sql` tetap untuk project baru yang masih kosong.
