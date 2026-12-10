# Panduan admin: pendaftaran merchant (0.5.2+)

Semua langkah di Supabase Dashboard, project Kumpaw-dev.

## Melihat pendaftaran
- **Table Editor > merchant_applications**: semua isi formulir (hanya admin yang bisa melihat semua baris).
- Kolom `document_path` menunjuk file KTP/akta di **Storage > merchant-docs** (`<user_id>/<file>`). Buka file dari sana; jangan unduh ke perangkat pribadi kecuali perlu, dan hapus salinan setelah verifikasi.

## Mengubah status
SQL Editor:
```sql
select private.admin_set_application_status('<id>', 'contacted', 'Telepon 10/12');
-- status: new, contacted, approved, rejected
```

## Pembersihan bulanan (wajib, UU PDP)
Baris pendaftaran otomatis dihapus 12 bulan setelah pembaruan terakhir. File di Storage tidak bisa dihapus dari SQL, jadi sebulan sekali:
```sql
select * from private.merchant_docs_orphans;
```
Hapus setiap `path` yang muncul di **Storage > merchant-docs** (centang file > Delete). Daftar ini berisi file dari pendaftaran yang sudah ditarik, kedaluwarsa, atau tidak jadi dikirim (lebih dari 24 jam).

## Demo merchants (0.5.8)
Migration 012 adds 15 fictional businesses (5 vets, 5 pet shops, 5 grooming salons in Jakarta) with `is_demo = true` so the map can be tried. The app shows them with a "Contoh (data demo)" badge; they cannot be called or booked. Before real merchants go live, remove them in the SQL Editor:

```sql
delete from public.merchants where is_demo;
```
