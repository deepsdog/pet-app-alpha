# Panduan admin: foto & video anabul (0.6.1+)

Semua langkah di Supabase Dashboard, project Kumpaw-dev, **SQL Editor**.

## Antrean tinjauan (laporan)
Unggahan disembunyikan otomatis bila dilaporkan 3 pengguna berbeda (2 untuk
unggahan Publik, "penyiksaan hewan" atau "pornografi"). Kolom `visibility` = friends/public. Cek sekali sehari:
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

## Pembersihan bulanan
File yang tidak lagi punya unggahan (dihapus admin, gagal diunggah, akun lama):
```sql
select * from private.pet_posts_orphans;
```
Hapus setiap `name` yang muncul di **Storage > pet-posts** (centang file > Delete). Pengguna yang membuka
tab Anabul membersihkan sisa file mereka sendiri secara otomatis.
