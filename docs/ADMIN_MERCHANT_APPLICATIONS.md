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

## Menampilkan usaha di peta (migration 024)
Usaha tampil otomatis begitu **dua syarat** terpenuhi, urutannya bebas:
1. Pemilik menekan "Tampilkan di peta" (Layanan > Pendaftaran usaha saya): menandai lokasi dan menyetujui data usaha ditampilkan.
2. Admin memilih **Disetujui** di aplikasi (Layanan > Pendaftar merchant).

Sebelum menyetujui: cocokkan KTP/akta dengan nama pendaftar, buka titik lokasi, dan untuk klinik hewan periksa izin praktik.

- Mengubah status dari Disetujui ke status lain menyembunyikan usaha dari peta; Disetujui lagi menampilkannya kembali.
- Pemilik dapat menghapus usahanya sendiri kapan saja.
- 15 merchant contoh dari migration 012 dihapus oleh migration 024. Jangan memasukkan usaha yang belum mendaftar sendiri.
