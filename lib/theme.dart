import 'package:flutter/material.dart';

/// Kumpaw look: warm cream background, coral and teal from the logo,
/// rounded type (Fredoka for titles, Nunito for text) and soft rounded shapes.
class KumpawColors {
  static const coral = Color(0xffef6f5e);
  // Coral for buttons and text: white on it 5.1:1, on cream 4.8:1 (WCAG AA).
  // The light coral stays for illustrations, accents and the logo.
  static const coralDeep = Color(0xffbf4434);
  // "Segera hadir" label: neutral, not button-like (6:1).
  static const labelBg = Color(0xfffff1e6);
  static const labelText = Color(0xff8c4a2f);
  static const teal = Color(0xff3fb8af);
  // Teal for text and links on light backgrounds (5.5:1 on white).
  static const tealDark = Color(0xff23756f);
  static const cream = Color(0xfffff7ec);
  static const butter = Color(0xffffe9b8);
  static const peach = Color(0xffffe1d8);
  static const mint = Color(0xffd7f2ee);
  static const ink = Color(0xff4a3b35);
  static const muted = Color(0xff8c7a72);
  // Secondary text on white/cream with >= 4.5:1 contrast (WCAG AA).
  static const inkSoft = Color(0xff6f5d55);
  static const myBubble = Color(0xffffd9cf);
  static const theirBubble = Colors.white;
}

const _body = 'Nunito';
const _display = 'Fredoka';

ThemeData kumpawTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: KumpawColors.coral,
    primary: KumpawColors.coralDeep,
    onPrimary: Colors.white,
    secondary: KumpawColors.teal,
    onSecondary: Colors.white,
    surface: KumpawColors.cream,
    onSurface: KumpawColors.ink,
    primaryContainer: KumpawColors.peach,
    secondaryContainer: KumpawColors.mint,
    tertiaryContainer: KumpawColors.butter,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: _body,
  );
  TextStyle? d(TextStyle? s, {FontWeight w = FontWeight.w600}) =>
      s?.copyWith(fontFamily: _display, fontWeight: w, color: KumpawColors.ink);
  final text = base.textTheme.apply(
    bodyColor: KumpawColors.ink,
    displayColor: KumpawColors.ink,
  );
  final rounded = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(22),
  );
  return base.copyWith(
    scaffoldBackgroundColor: KumpawColors.cream,
    textTheme: text.copyWith(
      displayLarge: d(text.displayLarge),
      displayMedium: d(text.displayMedium),
      displaySmall: d(text.displaySmall),
      headlineLarge: d(text.headlineLarge),
      headlineMedium: d(text.headlineMedium),
      headlineSmall: d(text.headlineSmall),
      titleLarge: d(text.titleLarge),
      titleMedium: d(text.titleMedium, w: FontWeight.w500),
      bodyLarge: text.bodyLarge?.copyWith(fontWeight: FontWeight.w700),
      bodyMedium: text.bodyMedium?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      bodySmall: text.bodySmall?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      labelLarge: text.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
        fontSize: 15,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: KumpawColors.cream,
      foregroundColor: KumpawColors.ink,
      surfaceTintColor: Colors.transparent,
      centerTitle: true,
      elevation: 0,
      titleTextStyle: const TextStyle(
        fontFamily: _display,
        fontWeight: FontWeight.w600,
        fontSize: 22,
        color: KumpawColors.ink,
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      shape: rounded.copyWith(
        side: const BorderSide(color: Color(0xfff6e3d3), width: 1.5),
      ),
      margin: const EdgeInsets.symmetric(vertical: 6),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(50),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: _body,
          fontWeight: FontWeight.w800,
          fontSize: 16,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        shape: const StadiumBorder(),
        foregroundColor: KumpawColors.ink,
        backgroundColor: Colors.white,
        side: const BorderSide(color: Color(0xfff2d6c6), width: 1.5),
        textStyle: const TextStyle(
          fontFamily: _body,
          fontWeight: FontWeight.w700,
          fontSize: 15,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: KumpawColors.coralDeep,
        textStyle: const TextStyle(
          fontFamily: _body,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(22),
        borderSide: const BorderSide(color: Color(0xfff2d6c6)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(22),
        borderSide: const BorderSide(color: Color(0xfff2d6c6), width: 1.5),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(22),
        borderSide: const BorderSide(color: KumpawColors.coralDeep, width: 2),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: const StadiumBorder(),
      side: const BorderSide(color: Color(0xfff2d6c6)),
      backgroundColor: Colors.white,
      selectedColor: KumpawColors.peach,
      labelStyle: const TextStyle(
        fontFamily: _body,
        fontWeight: FontWeight.w700,
        color: KumpawColors.ink,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: KumpawColors.peach,
      surfaceTintColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.all(
        const TextStyle(
          fontFamily: _body,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(18)),
      ),
    ),
    dialogTheme: DialogThemeData(shape: rounded),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: KumpawColors.cream,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: KumpawColors.coralDeep,
      foregroundColor: Colors.white,
      elevation: 2,
      shape: StadiumBorder(),
      extendedTextStyle: TextStyle(
        fontFamily: _body,
        fontWeight: FontWeight.w800,
        fontSize: 15,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: KumpawColors.ink,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
  );
}
