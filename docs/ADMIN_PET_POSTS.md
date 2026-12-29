# Panduan admin: foto & video anabul (0.6.1+)

Semua langkah di Supabase Dashboard, project Kumpaw-dev, **SQL Editor**.

## Antrean tinjauan (laporan)
Sejak 0.6.2, unggahan disembunyikan otomatis hanya oleh pelapor **tepercaya** (akun berumur minimal 7 hari
dan punya minimal 1 hewan): 3 pelapor tepercaya untuk spam/lainnya/bukan hewan, 2 untuk "penyiksaan hewan"
atau "pornografi". Laporan dari akun baru tetap masuk antrean di bawah (kolom `reports` vs `trusted_reports`).
Kolom `visibility` = friends/public. Cek sekali sehari:
```sql
select * from private.pet_posts_review;
```
Kolom `media_path` menunjuk file di **Storage > pet-posts**; buka dari sana untuk melihat isinya.

- Tidak melanggar, tampilkan lagi:
  ```sql
  update public.pet_posts set hidden_at = null, hidden_reason = null where id = '<id>';
  delete from public.pet_post_reports where post_id = '<id>';
  ```
- Melanggar (mis. bukan hewan peliharaan), hapus:
  ```sql
  delete from public.pet_posts where id = '<id>';
  ```
  File di Storage dihapus oleh langkah pembersihan di bawah.
- Menyembunyikan manual tanpa menunggu laporan:
  ```sql
  update public.pet_posts set hidden_at = now(), hidden_reason = 'admin' where id = '<id>';
  ```

Laporan juga tercatat di tabel `reports` dengan awalan `[pet post <id>]`.

## Foto tanpa hewan
Sejak migration 045 (2026-12-29) semua foto boleh dan menandai hewan tidak wajib; pemeriksaan otomatis mati.
Sejak migration 028 foto diperiksa otomatis; lihat docs/ANIMAL_CHECK.md untuk menampilkan foto yang salah
ditolak, mengubah ambang, atau mematikan pemeriksaan.

## Pemakaian penyimpanan (Supabase Free = 1 GB total, 5 GB unduhan/bulan)
```sql
select count(*) as unggahan, pg_size_pretty(sum(size_bytes)) as total,
       count(*) filter (where kind = 'video') as video
  from public.pet_posts;
```
Batas di aplikasi (bisa diubah tanpa rilis baru):
```sql
select * from private.settings where key like 'post_%' or key like 'max_post%' or key like 'max_%posts%';
-- contoh: naikkan total setelah upgrade ke Pro
update private.settings set value = 50000 where key = 'max_post_storage_mb_total';
```
Bila total mendekati `max_post_storage_mb_total` (default 700 MB), unggahan baru ditolak dengan pesan
"Penyimpanan Kumpaw sedang penuh". Pilihan: upgrade Supabase Pro (US$25/bulan: 100 GB, 250 GB unduhan)
atau pindahkan video ke penyimpanan lain (mis. Cloudflare R2).

## Pembersihan otomatis harian (0.6.2)
Sejak 0.6.2 setiap akun hanya boleh punya 6 file yang belum menjadi unggahan dan 30 unggahan file per jam;
kuota akun dan total proyek menghitung semua file di bucket. Sisa file dihapus tiap hari oleh Edge Function
`cleanup-post-media`. Sejak 2026-12-13 deploy, secret dan jadwalnya dipasang otomatis oleh workflow GitHub
"Supabase (migration + Edge Function)" (lihat `docs/SUPABASE_DEPLOY.md`). Cara manual (sekali pasang):
1. `supabase functions deploy cleanup-post-media --no-verify-jwt`
2. `supabase secrets set CLEANUP_TOKEN=<acak, minimal 32 karakter>`
3. Dashboard > Integrations > Cron > Create job: harian 03.30, tipe "Supabase Edge Function",
   `cleanup-post-media`, metode POST, header `x-cleanup-token: <token yang sama>`.

## Pembersihan manual (bila Edge Function belum dipasang)
File yang tidak lagi punya unggahan (dihapus admin, gagal diunggah, akun lama):
```sql
select * from private.pet_posts_orphans;
```
Hapus setiap `name` yang muncul di **Storage > pet-posts** (centang file > Delete). Pengguna yang membuka
tab Anabul membersihkan sisa file mereka sendiri secara otomatis.

## Flash (0.6.5, migration 018)
- Laporan Flash masuk ke antrean laporan biasa (`public.reports`) dengan alasan berawalan `[flash <id>]`.
- Lihat Flash yang dilaporkan (selama masih di arsip pemilik, 7 hari):
  `select id, owner_id, media_path, caption, created_at from public.flashes where id = '<id>';`
  Fotonya ada di Storage > bucket `flash` > path `media_path`.
- Hapus Flash: `delete from public.flashes where id = '<id>';` (berkasnya dihapus Edge Function `cleanup-post-media` keesokan harinya).
- Edge Function `cleanup-post-media` sejak 0.6.5 juga membersihkan bucket `flash`: deploy ulang sekali (`supabase functions deploy cleanup-post-media --no-verify-jwt`).
- Batas bisa diubah di `private.settings` (kunci berawalan `flash_` dan `max_flash_`).
