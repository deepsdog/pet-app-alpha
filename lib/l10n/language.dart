import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'strings_en.dart';

/// Languages the app can show. Indonesian is the source language: every
/// user-facing text is written in Indonesian in the code and wrapped in [tr];
/// English comes from [stringsEn].
enum AppLang {
  id('Bahasa Indonesia'),
  en('English');

  const AppLang(this.nativeName);
  final String nativeName;
}

/// The language chosen by the user, saved on the device.
///
/// First start: follows the device language when it is English, otherwise
/// Indonesian. After the user picks a language it is remembered.
class AppLanguage extends ChangeNotifier {
  AppLanguage._();
  static final AppLanguage instance = AppLanguage._();
  static const prefsKey = 'app_language';

  AppLang _lang = AppLang.id;
  AppLang get lang => _lang;

  /// True on the very first start (nothing saved yet): the app then asks the
  /// user to pick a language before anything else (Pak D 2026-12-14).
  bool _needsChoice = false;
  bool get needsChoice => _needsChoice;
  bool get isEnglish => _lang == AppLang.en;
  Locale get locale => Locale(_lang.name);

  /// Reads the saved choice (or the device language). Call before runApp.
  Future<void> load() async {
    String? saved;
    var storageOk = true;
    try {
      saved = (await SharedPreferences.getInstance()).getString(prefsKey);
    } catch (_) {
      saved = null; // storage unavailable: fall back to the device language
      storageOk = false;
    }
    // Ask only when the choice can be remembered, so it is asked once.
    _needsChoice = storageOk && !AppLang.values.any((l) => l.name == saved);
    _lang = resolve(saved, PlatformDispatcher.instance.locale.languageCode);
  }

  /// Saved choice wins; otherwise English only for English devices.
  static AppLang resolve(String? saved, String deviceLanguage) {
    for (final l in AppLang.values) {
      if (l.name == saved) return l;
    }
    return deviceLanguage == 'en' ? AppLang.en : AppLang.id;
  }

  Future<void> set(AppLang lang) async {
    final wasAsking = _needsChoice;
    _needsChoice = false;
    if (lang == _lang && !wasAsking) return;
    _lang = lang;
    notifyListeners();
    _rebuildAll();
    try {
      await (await SharedPreferences.getInstance()).setString(
        prefsKey,
        lang.name,
      );
    } catch (_) {
      // Not saved; the choice still applies until the app is closed.
    }
  }

  /// For tests: switch language without touching device storage.
  @visibleForTesting
  void debugSet(AppLang lang, {bool needsChoice = false}) {
    _lang = lang;
    _needsChoice = needsChoice;
    notifyListeners();
    _rebuildAll();
  }

  /// Texts are looked up while widgets build, so every widget is rebuilt
  /// once when the language changes (navigation and form state are kept).
  static void _rebuildAll() {
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(mark);
  }
}

/// Translates an Indonesian UI text to the current language.
///
/// Placeholders `{0}`, `{1}`… are filled from [args] in both languages.
/// A text without an English entry falls back to Indonesian.
String tr(String id, [List<Object?> args = const []]) {
  var s = AppLanguage.instance.isEnglish ? (stringsEn[id] ?? id) : id;
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i]}');
  }
  return s;
}

/// Label for a species value stored in the database ("Dog" → "Anjing"/"Dog").
String speciesLabel(String v) => switch (v) {
  'Dog' => tr('Anjing'),
  'Cat' => tr('Kucing'),
  'Rabbit' => tr('Kelinci'),
  'Hamster' => 'Hamster',
  'Hedgehog' => tr('Landak'),
  'SugarGlider' => 'Sugar glider',
  'Turtle' => tr('Kura-kura'),
  'Bird' => tr('Burung'),
  'Reptile' => tr('Reptil'),
  'Fish' => tr('Ikan'),
  'Other' => tr('Lainnya'),
  _ => v,
};

/// Emoji shown next to an animal (there is none for a sugar glider).
String speciesEmoji(String v) => switch (v) {
  'Dog' => '🐶',
  'Cat' => '🐱',
  'Rabbit' => '🐰',
  'Hamster' => '🐹',
  'Hedgehog' => '🦔',
  'SugarGlider' => '🐿️',
  'Bird' => '🐦',
  'Turtle' => '🐢',
  'Reptile' => '🦎',
  'Fish' => '🐠',
  _ => '🐾',
};
