# Pemeriksaan foto: harus ada hewan (migration 028, 038)

Permintaan Pak D (2026-12-26): "foto yang diupload harus ada binatangnya, tidak boleh manusia saja atau lokasi saja".

**Status:** dimatikan di server sejak 2026-12-28 atas permintaan Pak D, karena menolak foto jelas seekor poodle berbaju dan berkacamata. Dinyalakan lagi hanya dengan persetujuan beliau (lihat "Matikan / nyalakan").

## Yang berlaku
| Unggahan di tab Anabul | Perlakuan |
|---|---|
| Foto hewan apa pun, termasuk bersama orang | Terbit |
| Foto orang saja, tempat, makanan, barang, boneka | Ditolak, dengan pesan yang jelas; berkasnya dihapus |
| Foto dari aplikasi versi lama, atau saat pemeriksaan tidak terjangkau | Tersimpan tetapi tersembunyi, terbit sendiri setelah lolos (biasanya dalam 1-2 menit) |
| Video | Tidak diperiksa; tetap bisa dilaporkan "Bukan hewan peliharaan" |

Foto profil, foto hewan di profil, Flash, dan pet hilang tidak diperiksa. Unggahan yang sudah ada sebelum 028 tidak berubah.

## Cara kerja
1. Aplikasi mengunggah foto, lalu memanggil Edge Function `check-post-photo`.
2. Fungsi menilai foto (0 = tidak ada hewan, 1 = ada hewan) dengan model kecil di dalam fungsi itu sendiri. Tidak ada layanan AI berbayar dan foto tidak keluar dari Supabase.
3. Nilainya disimpan di `private.post_photo_checks`; `create_pet_post` menolak foto yang tidak lolos. Aturan ini ada di server, jadi tidak bisa dilewati dengan aplikasi yang diubah.
4. Job `kumpaw-check-post-photo` memanggil fungsi setiap menit hanya bila ada foto yang menunggu.

## Admin (SQL Editor)
```sql
-- Foto yang disembunyikan karena tidak ada hewan / masih menunggu
select * from private.pet_posts_review where hidden_reason in ('no_animal', 'photo_check');
-- Ternyata ada hewannya: tampilkan
update public.pet_posts set hidden_at = null, hidden_reason = null where id = '<id>';
-- Lebih longgar / lebih ketat (0-1), tanpa rilis baru
update private.settings set value = 0.6 where key = 'post_photo_min_score';
-- Matikan (0) / nyalakan (1) pemeriksaan. Sejak migration 038 satu baris ini cukup;
-- sebelumnya post_photo_min_score juga harus 0.
update private.settings set value = 0 where key = 'post_photo_check';
```

## Model
MobileNetV3-Large (ImageNet) dengan lapisan akhir yang dilatih pada 14.868 foto Open Images. Diukur pada 9.942 foto lain yang tidak dipakai melatih, dengan ambang 0,6:

| Foto | Model pertama | Model sekarang (2026-12-28) |
|---|---|---|
| Ada hewan (4.744) diterima | 96,5% | 97,9% |
| Orang bersama hewan (1.393) diterima | 90,7% | 96,1% |
| Anjing/kucing berbaju atau beraksesori (127) diterima | 97,6% | 97,6% |
| Orang saja (3.087) ditolak | 97,9% | 96,1% |
| Tempat (1.165) ditolak | 97,4% | 97,5% |
| Boneka, patung, gambar (691) ditolak | 94,8% | 92,3% |

Per jenis, model sekarang: anjing 99,5%, kucing 99,6%, landak 24 dari 24, hamster 37 dari 37, kelinci 97,3%, kura-kura 36 dari 39.

Poodle berbaju dan berkacamata yang ditolak pada 2026-12-28 mendapat nilai 0,21 dari model pertama; potongan tangkapan layarnya kini mendapat 0,98-0,99 (sebelumnya 0,36-0,40). Foto itu tidak dipakai untuk melatih. Tambahan latihannya: 6.349 foto berisi hewan berpakaian, orang bersama hewan, dan orang berpakaian tanpa hewan (60% untuk melatih, 40% untuk menguji).

Yang paling sering salah: hewan sangat kecil atau jauh di foto, dan patung atau boneka hewan yang mirip asli. Ambang dan bobot dipilih dengan melihat foto uji yang sama, jadi angka di pemakaian nyata bisa sedikit lebih rendah.

`tool/animal_check/` berisi skrip untuk membuat ulang `supabase/functions/check-post-photo/model.js`.
Lisensi: MobileNetV3 dari Keras Applications (Apache 2.0); label Open Images (CC BY 4.0) dan fotonya (CC BY 2.0) hanya dipakai untuk melatih dan menguji, tidak disimpan di repo.
