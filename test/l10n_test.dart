// Language choice (Bahasa Indonesia / English) and the English text table.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/l10n/language.dart';
import 'package:kumpaw/l10n/strings_en.dart';
import 'package:kumpaw/main.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/services/demo_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'connected_test.dart' show pumpHome;
import 'qa_fixes_test.dart' show pumpApp;

/// Turns the source text of a Dart string literal into its runtime value.
String _unescape(String s) => s.replaceAllMapped(
  RegExp(r'\\(.)'),
  (m) => switch (m[1]) {
    'n' => '\n',
    't' => '\t',
    _ => m[1]!,
  },
);

/// Every Indonesian text passed to tr('…') in lib/.
Map<String, String> _trTexts() {
  final call = RegExp(r"(?<![\w.])tr\(\s*'((?:[^'\\]|\\.)*)'");
  final out = <String, String>{};
  for (final f in Directory('lib').listSync(recursive: true)) {
    if (f is! File || !f.path.endsWith('.dart')) continue;
    if (f.path.endsWith('strings_en.dart')) continue;
    for (final m in call.allMatches(f.readAsStringSync())) {
      out[_unescape(m[1]!)] = f.path;
    }
  }
  return out;
}

Set<String> _placeholders(String s) =>
    RegExp(r'\{\d+\}').allMatches(s).map((m) => m[0]!).toSet();

void main() {
  tearDown(() => AppLanguage.instance.debugSet(AppLang.id));

  test('every tr() text has an English translation', () {
    final texts = _trTexts();
    expect(texts.length, greaterThan(400));
    final missing = [
      for (final e in texts.entries)
        if (!stringsEn.containsKey(e.key)) '${e.value}: ${e.key}',
    ];
    expect(missing, isEmpty, reason: 'Add these to lib/l10n/strings_en.dart');
  });

  test('English texts keep the same placeholders and are not empty', () {
    for (final e in stringsEn.entries) {
      expect(e.value.trim(), isNotEmpty, reason: e.key);
      // EN may drop a placeholder only when ID repeats the value elsewhere
      // (e.g. "{0} maks. {1} karakter / max {2}"), never invent one.
      expect(
        _placeholders(e.value).difference(_placeholders(e.key)),
        isEmpty,
        reason: e.key,
      );
    }
  });

  test('no entry in the English table is unused', () {
    final texts = _trTexts();
    final unused = stringsEn.keys.where((k) => !texts.containsKey(k)).toList();
    expect(unused, isEmpty);
  });

  test('tr() translates, fills placeholders and falls back to Indonesian', () {
    expect(tr('Simpan'), 'Simpan');
    expect(tr('{0} anggota', [3]), '3 anggota');
    AppLanguage.instance.debugSet(AppLang.en);
    expect(tr('Simpan'), 'Save');
    expect(tr('{0} anggota', [3]), '3 members');
    expect(tr('Teks baru tanpa terjemahan'), 'Teks baru tanpa terjemahan');
    expect(speciesLabel('Cat'), 'Cat');
    AppLanguage.instance.debugSet(AppLang.id);
    expect(speciesLabel('Cat'), 'Kucing');
  });

  test('first start follows the device; a saved choice wins', () {
    expect(AppLanguage.resolve(null, 'en'), AppLang.en);
    expect(AppLanguage.resolve(null, 'id'), AppLang.id);
    expect(AppLanguage.resolve(null, 'ja'), AppLang.id);
    expect(AppLanguage.resolve('id', 'en'), AppLang.id);
    expect(AppLanguage.resolve('en', 'id'), AppLang.en);
    expect(AppLanguage.resolve('xx', 'id'), AppLang.id);
  });

  test('the choice is saved and loaded again', () async {
    SharedPreferences.setMockInitialValues({});
    await AppLanguage.instance.set(AppLang.en);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppLanguage.prefsKey), 'en');
    AppLanguage.instance.debugSet(AppLang.id);
    await AppLanguage.instance.load();
    expect(AppLanguage.instance.lang, AppLang.en);
  });

  testWidgets('login screen switches to English and back', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpApp(tester, const Login());
    expect(find.text('Lupa kata sandi?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('language-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lang-en')));
    await tester.pumpAndSettle();
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('Lupa kata sandi?'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('language-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lang-id')));
    await tester.pumpAndSettle();
    expect(find.text('Masuk'), findsOneWidget);
  });

  testWidgets('home menu has Bahasa / Language; tabs follow the choice', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await pumpHome(tester);
    expect(find.text('Beranda'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bahasa / Language'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lang-en')));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Services'), findsOneWidget);
    expect(find.text('Beranda'), findsNothing);
  });

  testWidgets('signed-in home shows the language button without the menu', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await pumpHome(tester);
    await tester.tap(find.byKey(const ValueKey('language-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lang-en')));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('EN'), findsOneWidget);
  });

  testWidgets('demo app language button uses the same setting', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(KumpawApp(store: DemoStore()));
    expect(find.text('Mulai demo'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('language-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lang-en')));
    await tester.pumpAndSettle();
    expect(find.text('Start demo'), findsOneWidget);
    expect(AppLanguage.instance.isEnglish, isTrue);
  });
}
