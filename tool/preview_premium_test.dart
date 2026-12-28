// Previews of the Premium page (041).
// Run: flutter test tool/preview_premium_test.dart --update-goldens
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/premium_screen.dart';
import 'package:kumpaw/services/premium.dart';
import 'package:kumpaw/theme.dart';

import '../test/premium_test.dart' show FakePremiumBackend, FakeStore, open;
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
  Widget page(PremiumInfo info) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: kumpawTheme(),
    home: PremiumScreen(
      premium: PremiumService(FakePremiumBackend(info), FakeStore(), 'u1'),
    ),
  );
  testWidgets(
    'on sale',
    (tester) => shoot(tester, page(open), '52_premium_dijual'),
  );
  testWidgets(
    'not on sale yet',
    (tester) => shoot(tester, page(const PremiumInfo()), '53_premium_segera'),
  );
}
