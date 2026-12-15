// Previews for the language choice (0.6.10). Run:
// ignore_for_file: invalid_use_of_visible_for_testing_member
// flutter test tool/preview_language_test.dart --update-goldens
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/l10n/language.dart';
import 'package:kumpaw/l10n/language_picker.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/theme.dart';

import '../test/connected_test.dart' show FakeBackend;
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
  tearDown(() => AppLanguage.instance.debugSet(AppLang.id));

  testWidgets('first start', (tester) async {
    await shoot(
      tester,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kumpawTheme(),
        home: const FirstLanguageScreen(),
      ),
      'lang_1_first_start',
    );
  });

  for (final l in AppLang.values) {
    testWidgets('communities tab ${l.name}', (tester) async {
      AppLanguage.instance.debugSet(l);
      await shoot(
        tester,
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: kumpawTheme(),
          home: CommunitiesTab(backend: FakeBackend()),
        ),
        'lang_2_tab_${l.name}',
      );
    });
  }
}
