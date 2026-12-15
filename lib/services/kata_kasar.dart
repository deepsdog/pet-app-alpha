// Filter kata kasar di app (0.6.4). Server tetap penentu akhir: trigger
// private.tolak_kata_kasar (migration 017) memakai pola yang sama. Pemeriksaan
// di sini hanya agar pengguna langsung dapat pesan yang jelas, dan agar foto/
// video tidak terlanjur diunggah bila caption-nya akan ditolak.
import 'kata_kasar_pola.dart';
import '../l10n/language.dart';

final RegExp _pola = RegExp(kataKasarPola);

String get pesanNamaKasar =>
    tr('Nama mengandung kata kasar atau tidak pantas. Silakan ganti.');
String get pesanTeksKasar =>
    tr('Teks mengandung kata kasar atau tidak pantas. Silakan ubah.');

/// true bila [t] mengandung kata kasar (termasuk anj1ng, a5u, k.o.n.t.o.l).
bool mengandungKataKasar(String? t) =>
    t != null && t.isNotEmpty && _pola.hasMatch(t.toLowerCase());

class KataKasarException implements Exception {
  final String message;
  const KataKasarException(this.message);
  @override
  String toString() => message;
}

/// Lempar [KataKasarException] bila salah satu nama/teks mengandung kata kasar.
void tolakKataKasar({
  List<String?> nama = const [],
  List<String?> teks = const [],
}) {
  if (nama.any(mengandungKataKasar)) throw KataKasarException(pesanNamaKasar);
  if (teks.any(mengandungKataKasar)) throw KataKasarException(pesanTeksKasar);
}
