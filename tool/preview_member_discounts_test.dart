// Previews of the Premium discount screens (037).
// Run: flutter test tool/preview_member_discounts_test.dart --update-goldens
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/member_discount_screens.dart';
import 'package:kumpaw/services/member_discounts.dart';
import 'package:kumpaw/theme.dart';

import '../test/member_discounts_test.dart' show FakeDiscounts, grooming;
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
  final member = FakeDiscounts(
    offers: MemberOffers(
      premium: true,
      offers: [grooming(), grooming(used: true)],
    ),
  );
  Widget merchant() => app(
    MerchantDiscountScreen(
      discounts: FakeDiscounts(
        businesses: [
          BusinessOffers('m1', 'Salon Contoh', [grooming()]),
        ],
        answer: CodeCheck('ok', offer: grooming()),
      ),
      merchantId: 'm1',
      businessName: 'Salon Contoh',
    ),
  );

  testWidgets('member', (tester) async {
    await shoot(
      tester,
      app(MemberOffersScreen(discounts: member)),
      '45_diskon_anggota',
    );
  });
  testWidgets('code', (tester) async {
    await shoot(
      tester,
      app(MemberOffersScreen(discounts: member)),
      '46_diskon_kode',
      then: () async {
        await tester.tap(find.byKey(const ValueKey('use-offer-o1')).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('make-code')));
      },
    );
  });
  testWidgets('business checks', (tester) async {
    await shoot(
      tester,
      merchant(),
      '47_diskon_periksa_kode',
      then: () async {
        await tester.enterText(find.byKey(const Key('check-code')), '123456');
        await tester.tap(find.byKey(const Key('check-code-button')));
      },
    );
  });
  testWidgets('business offers', (tester) async {
    await shoot(
      tester,
      merchant(),
      '48_diskon_formulir',
      then: () => tester.drag(find.byType(ListView), const Offset(0, -2000)),
    );
  });
}
