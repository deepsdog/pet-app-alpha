# Panduan admin: pengumuman pet hilang (0.6.3+)

Semua langkah di Supabase Dashboard, **SQL Editor**. Migrasi: `supabase/migrations/016_lost_pets.sql`.

## Antrean tinjauan (laporan)
Pengumuman disembunyikan otomatis bila dilaporkan 3 pengguna tepercaya berbeda (akun ≥ 7 hari dan punya hewan, aturan 015)
(alasan: `fake` palsu/penipuan, `not_pet`, `spam`, `other`). Cek sekali sehari:
```sql
select * from private.lost_pets_review;
```
Kolom `photo_path` menunjuk file di **Storage > lost-pets**.

- Tidak melanggar, tampilkan lagi:
  ```sql
  update public.lost_pet_alerts set hidden_at = null, hidden_reason = null where id = '<id>';
  delete from public.lost_pet_reports where alert_id = '<id>';
  ```
- Melanggar (mis. penipuan minta tebusan), hapus:
  ```sql
  delete from public.lost_pet_alerts where id = '<id>';
  ```
- Menyembunyikan manual: `update public.lost_pet_alerts set hidden_at = now(), hidden_reason = 'admin' where id = '<id>';`

Laporan juga tercatat di tabel `reports` dengan awalan `[lost pet <id>]`.

## Pembersihan
- Pengumuman ditemukan/ditutup/kedaluwarsa dihapus otomatis setelah 30 hari (saat ada yang membuka daftar pet hilang).
- Foto tanpa pengumuman: aplikasi menghapus milik pengguna sendiri saat layar "Pet hilang" dibuka. Untuk sisanya:
  ```sql
  select * from private.lost_pets_orphans;
  ```
  lalu hapus file tersebut di Storage > lost-pets.

## Pengaturan (`private.settings`)
| key | bawaan | arti |
|---|---|---|
| `lost_radius_km` | 10 | pengumuman dalam radius ini tampil lebih dulu dan memicu notifikasi; semua pengguna melihat semua pengumuman aktif (043) |
| `lost_max_active` | 3 | pengumuman aktif per akun |
| `lost_max_per_day` | 5 | pengumuman baru per akun per 24 jam |
| `lost_active_days` | 30 | masa aktif (bisa diperpanjang pemilik) |
| `lost_keep_days` | 30 | simpan setelah ditemukan/ditutup/kedaluwarsa |
| `max_lost_search_per_hour` | 120 | pencarian per akun per jam |
| `max_sightings_per_hour` | 20 | laporan "Saya melihatnya" per akun per jam |
| `lost_hide_report_count` | 3 | pelapor berbeda sebelum disembunyikan |
