// Previews of the merchant bank account form and the administrator's check.
// Run: flutter test tool/preview_payout_test.dart --update-goldens
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/payout_screens.dart';
import 'package:kumpaw/services/payout.dart';
import 'package:kumpaw/theme.dart';

import '../test/payout_test.dart' show FakePayouts;
import 'preview_test.dart' show loadFont, shoot;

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
  Widget app(Widget home) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: kumpawTheme(),
    home: home,
  );

  testWidgets('merchant form', (tester) async {
    await shoot(
      tester,
      app(
        PayoutFormScreen(
          payouts: FakePayouts(const PayoutOverview()),
          business: const PayoutBusiness(
            merchantId: 'm1',
            name: 'Klinik Contoh',
          ),
        ),
      ),
      '40_rekening_formulir',
    );
  });

  testWidgets('administrator check', (tester) async {
    await shoot(
      tester,
      app(
        PayoutReviewScreen(
          payouts: FakePayouts(const PayoutOverview(), const [
            AdminPayoutAccount(
              merchantId: 'm1',
              businessName: 'Klinik Contoh',
              bankName: 'BCA',
              accountNumber: '1234567890',
              holderName: 'PT KLINIK CONTOH',
              holderType: 'company',
              status: 'submitted',
              submittedAt: 't1',
            ),
          ]),
        ),
      ),
      '41_rekening_pemeriksaan',
    );
  });
}
