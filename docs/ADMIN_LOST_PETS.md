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

## Chat di pengumuman (044)
Nomor telepon tidak lagi diterima atau ditampilkan. Pesan disembunyikan otomatis setelah dilaporkan 3 pengguna tepercaya berbeda; laporannya ada di tabel `reports` dengan awalan `[lost pet <id> message <id pesan>]`.
```sql
select m.id, p.display_name, m.body, m.photo_path, m.hidden_at
  from public.lost_pet_messages m join public.profiles p on p.id = m.author
 where m.hidden_at is not null order by m.hidden_at desc;
```
- Tampilkan lagi: `update public.lost_pet_messages set hidden_at = null where id = '<id>';`
- Hapus: `delete from public.lost_pet_messages where id = '<id>';`
- Hapus permanen semua nomor lama di pengumuman (sudah tidak ditampilkan): `update public.lost_pet_alerts set contact_phone = null;`

## Pembersihan
- Pengumuman ditemukan/ditutup/kedaluwarsa dihapus otomatis setelah 30 hari (saat ada yang membuka daftar pet hilang).
- Foto tanpa pengumuman: aplikasi menghapus milik pengguna sendiri saat layar "Pet hilang" dibuka. Sisanya, termasuk foto chat, dihapus tiap hari oleh Edge Function `cleanup-post-media`. Untuk memeriksanya:
  ```sql
  select * from private.lost_pets_orphans;
  ```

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
| `max_lost_chat_per_hour` | 60 | pesan chat per akun per jam |
| `max_lost_chat_photos_per_day` | 20 | foto chat per akun per 24 jam |
| `max_lost_chat_storage_mb_user` | 30 | ruang foto chat per akun (MB) |
| `max_lost_chat_storage_mb_total` | 100 | ruang foto chat semua akun (MB) |
| `notify_lost_chat_gap_minutes` | 5 | jarak minimal bunyi notifikasi per pengumuman selama belum dibaca |
