import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/services/backend.dart';
import 'package:kumpaw/services/kata_kasar.dart';

void main() {
  final daftar = jsonDecode(
    File('tool/kata_kasar/daftar.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  List<String> list(String k) => List<String>.from(daftar[k] as List);

  test('kata kasar & variasinya ditolak', () {
    for (final s in list('uji_harus_ditolak')) {
      expect(mengandungKataKasar(s), isTrue, reason: s);
    }
  });

  test('kata wajar lolos (pantai, asuransi, Shih Tzu, anjing di Kumpaw)', () {
    for (final s in [
      ...list('uji_harus_lolos'),
      ...list('uji_teks_lolos'),
      ...list('uji_nama_ditolak'), // nama hewan wajar di Kumpaw
    ]) {
      expect(mengandungKataKasar(s), isFalse, reason: s);
    }
  });

  test('tolakKataKasar melempar pesan yang ditampilkan friendlyError', () {
    expect(
      () => tolakKataKasar(nama: ['Mochi', 'b4ngs4t']),
      throwsA(isA<KataKasarException>()),
    );
    try {
      tolakKataKasar(teks: ['halo', 'dasar babi']);
      fail('harus melempar');
    } catch (e) {
      expect(friendlyError(e), pesanTeksKasar);
    }
    tolakKataKasar(nama: ['Mochi', null], teks: ['Main ke pantai']);
  });
}
