# Kebijakan Kumpaw

Sumber tunggal semua kebijakan (Bahasa Indonesia, Markdown sederhana). Terjemahan bahasa Inggris di `legal/en/` (versi Indonesia yang berlaku); ubah keduanya bersamaan.

- `entity.json`: identitas Pengelola (nama badan hukum, alamat, email kontak/PIC data pribadi), tanggal berlaku dan versi. **Wajib diisi sebelum dipublikasikan.**
- `*.md`: isi kebijakan. Placeholder `{{PENGELOLA}}`, `{{ALAMAT}}`, `{{EMAIL}}`, `{{TANGGAL_BERLAKU}}`, `{{VERSI}}` diganti otomatis.
- `python3 tool/build_legal.py` menghasilkan:
  - `assets/legal/*.md` (dibaca di dalam app, bekerja offline), dan
  - `branding/web/legal/*.html` (halaman web di https://deepsdog.github.io/pet-app-alpha/legal/…, ikut terbit bersama web app).
- Tes `test/legal_test.dart` gagal jika hasil build tidak sama dengan sumber, atau jika `entity.json` masih kosong saat `LEGAL_REQUIRE_ENTITY=1`.

Format yang didukung: `#`/`##`/`###` judul, paragraf, daftar `- ` dan `1. `, **tebal**.
