# Pemeriksaan foto: harus ada hewan (migration 028)

Permintaan Pak D (2026-12-26): "foto yang diupload harus ada binatangnya, tidak boleh manusia saja atau lokasi saja".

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
-- Matikan / nyalakan pemeriksaan
update private.settings set value = 0 where key = 'post_photo_check';
```

## Model
MobileNetV3-Large (ImageNet) dengan lapisan akhir yang dilatih pada 11.059 foto Open Images. Diukur pada 7.402 foto lain yang tidak dipakai melatih, dengan ambang 0,6:

| Foto | Hasil |
|---|---|
| Ada hewan (3.611) | 98,4% diterima |
| Anjing 99,4%, kucing 99,0%, landak 24 dari 24, hamster 37 dari 37, kelinci 97,3%, kura-kura 36 dari 39 | diterima |
| Orang bersama hewan (387) | 94,1% diterima |
| Orang saja (1.680) | 98,2% ditolak |
| Tempat dan benda (1.165) | 97,4% ditolak |
| Boneka, patung, gambar (691) | 94,8% ditolak |

Yang paling sering salah: hewan sangat kecil atau jauh di foto, dan patung atau boneka hewan yang mirip asli. Ambang dan bobot dipilih dengan melihat foto uji yang sama, jadi angka di pemakaian nyata bisa sedikit lebih rendah.

`tool/animal_check/` berisi skrip untuk membuat ulang `supabase/functions/check-post-photo/model.ts`.
Lisensi: MobileNetV3 dari Keras Applications (Apache 2.0); label Open Images (CC BY 4.0) dan fotonya (CC BY 2.0) hanya dipakai untuk melatih dan menguji, tidak disimpan di repo.
