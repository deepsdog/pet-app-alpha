// Preview of phone verification by WhatsApp (migration 047). Run:
// flutter test tool/preview_phone_test.dart --update-goldens
// The numbers and the code are made up.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/phone_verify_screen.dart';
import 'package:kumpaw/services/phone.dart';
import 'package:kumpaw/theme.dart';

import '../test/phone_test.dart' show FakePhone;
import 'preview_test.dart' show loadFont, shoot;

class _Phone extends FakePhone {
  @override
  Future<PhoneClaim> start() async => const PhoneClaim(
    receiver: '6281100000000',
    message: 'Saya memverifikasi nomor WhatsApp ini untuk akun Kumpaw SAYA SENDIRI. Kode: 7F3A9-C21E4. Jangan kirim pesan ini jika Anda menerimanya dari orang lain.',
  );
}

void main() {
  setUpAll(() async {
    await loadFont('Nunito', [
      for (final w in [400, 600, 700, 800]) 'assets/fonts/Nunito-$w.ttf',
    ]);
    await loadFont('Fredoka', [
      for (final w in [500, 600, 700]) 'assets/fonts/Fredoka-$w.ttf',
    ]);
    await loadFont('MaterialIcons', [
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter'}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
  });

  testWidgets('phone verification', (t) async {
    await shoot(
      t,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: PhoneVerifyScreen(phone: _Phone()),
      ),
      '69_verifikasi_whatsapp',
    );
  });
}
