import 'package:flutter/material.dart';

import 'transitions.dart';

/// Kumpaw look (brand 2026-12): warm cream background, sunny yellow and
/// cocoa brown from the K logo, orange from the cat-and-dog mascot, rounded
/// type (Fredoka for titles, Nunito for text) and soft rounded shapes.
///
/// Field names are kept from the first palette so existing screens keep
/// working: `coral` is now the mascot orange, `teal*` the deep orange-brown.
/// Every text colour below is WCAG AA (>= 4.5:1) on cream, white and the
/// light fills it is used on.
class KumpawColors {
  // Logo yellow. Filled buttons and the FAB: cocoa text on it 7.7:1.
  static const sun = Color(0xfffcc528);
  // Mascot orange for illustrations and accents only. Not for text and
  // never white text on it (2.4:1).
  static const coral = Color(0xfff28c38);
  // Deep orange for links, text buttons and destructive buttons:
  // white on it 6.2:1, on cream 5.8:1, on white 6.2:1, on peach 4.9:1.
  static const coralDeep = Color(0xff9c4a0e);
  // "Segera hadir" label: neutral, not button-like (6.6:1).
  static const labelBg = Color(0xfffff0cc);
  static const labelText = Color(0xff7a4a12);
  static const teal = Color(0xff9c4a0e);
  // Accent text/icons on light backgrounds (6.4:1 on cream, 5.5:1 on mint).
  static const tealDark = Color(0xff8a4a12);
  static const cream = Color(0xfffff7e4);
  static const butter = Color(0xfffff0c9);
  // Light yellow: nav indicator, selected chips, avatars.
  static const peach = Color(0xffffe39a);
  // Light beige from the mascot dog: photo placeholders, soft avatars.
  static const mint = Color(0xfffbe3c4);
  // Cocoa brown from the logo: main text (11.5:1 on cream).
  static const ink = Color(0xff4e2d17);
  static const muted = Color(0xffa08a78);
  // Secondary text on white/cream/fills with >= 4.5:1 contrast (WCAG AA).
  static const inkSoft = Color(0xff7a5a44);
  static const line = Color(0xfff1dcb5);
  static const myBubble = Color(0xffffe39a);
  static const theirBubble = Colors.white;
}

const _body = 'Nunito';
const _display = 'Fredoka';

/// Filled button at 80% of the normal width and height (48 -> 38), for
/// secondary actions. The tap area stays 48 high; the text stays readable.
class SmallFilledButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Widget icon, label;
  const SmallFilledButton({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.label,
  });
  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    widthFactor: .8,
    child: FilledButton.icon(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(38),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        iconSize: 16,
        textStyle: const TextStyle(
          fontFamily: _body,
          fontWeight: FontWeight.w800,
          fontSize: 13,
        ),
      ),
      onPressed: onPressed,
      icon: icon,
      label: label,
    ),
  );
}

const _railLabel = TextStyle(
  fontFamily: _body,
  fontWeight: FontWeight.w700,
  fontSize: 13,
  color: KumpawColors.ink,
);

ThemeData kumpawTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: KumpawColors.sun,
    primary: KumpawColors.ink,
    onPrimary: Colors.white,
    secondary: KumpawColors.coralDeep,
    onSecondary: Colors.white,
    tertiary: KumpawColors.sun,
    onTertiary: KumpawColors.ink,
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
  TextStyle? d(TextStyle? s, double size, {FontWeight w = FontWeight.w700}) =>
      s?.copyWith(
        fontFamily: _display,
        fontWeight: w,
        fontSize: size,
        color: KumpawColors.ink,
      );
  final text = base.textTheme.apply(
    bodyColor: KumpawColors.ink,
    displayColor: KumpawColors.ink,
  );
  final rounded = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(22),
  );
  return base.copyWith(
    scaffoldBackgroundColor: KumpawColors.cream,
    pageTransitionsTheme: kumpawPageTransitions,
    textTheme: text.copyWith(
      displayLarge: d(text.displayLarge, 50),
      displayMedium: d(text.displayMedium, 40),
      displaySmall: d(text.displaySmall, 32),
      headlineLarge: d(text.headlineLarge, 28),
      headlineMedium: d(text.headlineMedium, 24),
      headlineSmall: d(text.headlineSmall, 21),
      titleLarge: d(text.titleLarge, 18),
      titleMedium: d(text.titleMedium, 15, w: FontWeight.w600),
      titleSmall: text.titleSmall?.copyWith(fontSize: 13),
      bodyLarge: text.bodyLarge?.copyWith(
        fontSize: 15,
        letterSpacing: .1,
        fontWeight: FontWeight.w700,
      ),
      bodyMedium: text.bodyMedium?.copyWith(
        fontSize: 14,
        letterSpacing: .1,
        fontWeight: FontWeight.w600,
      ),
      bodySmall: text.bodySmall?.copyWith(
        fontSize: 12.5,
        letterSpacing: .1,
        fontWeight: FontWeight.w600,
      ),
      labelLarge: text.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
        fontSize: 14,
        letterSpacing: .1,
      ),
      labelMedium: text.labelMedium?.copyWith(fontSize: 12),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: KumpawColors.cream,
      foregroundColor: KumpawColors.ink,
      surfaceTintColor: Colors.transparent,
      centerTitle: true,
      elevation: 0,
      titleTextStyle: const TextStyle(
        fontFamily: _display,
        fontWeight: FontWeight.w700,
        fontSize: 19,
        color: KumpawColors.ink,
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      shape: rounded.copyWith(
        side: const BorderSide(color: KumpawColors.line, width: 1.5),
      ),
      margin: const EdgeInsets.symmetric(vertical: 6),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: KumpawColors.sun,
        foregroundColor: KumpawColors.ink,
        disabledBackgroundColor: KumpawColors.line,
        disabledForegroundColor: KumpawColors.inkSoft,
        minimumSize: const Size.fromHeight(48),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: _body,
          fontWeight: FontWeight.w800,
          fontSize: 14.5,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        shape: const StadiumBorder(),
        foregroundColor: KumpawColors.ink,
        backgroundColor: Colors.white,
        side: const BorderSide(color: KumpawColors.ink, width: 1.5),
        textStyle: const TextStyle(
          fontFamily: _body,
          fontWeight: FontWeight.w700,
          fontSize: 13.5,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: KumpawColors.coralDeep,
        textStyle: const TextStyle(
          fontFamily: _body,
          fontWeight: FontWeight.w700,
          fontSize: 13.5,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(22),
        borderSide: const BorderSide(color: KumpawColors.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(22),
        borderSide: const BorderSide(color: KumpawColors.line, width: 1.5),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(22),
        borderSide: const BorderSide(color: KumpawColors.ink, width: 2),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: const StadiumBorder(),
      side: const BorderSide(color: KumpawColors.line),
      backgroundColor: Colors.white,
      selectedColor: KumpawColors.peach,
      labelStyle: const TextStyle(
        fontFamily: _body,
        fontWeight: FontWeight.w700,
        fontSize: 12.5,
        color: KumpawColors.ink,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: KumpawColors.peach,
      surfaceTintColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? KumpawColors.ink
              : KumpawColors.inkSoft,
        ),
      ),
      labelTextStyle: WidgetStateProperty.all(
        const TextStyle(
          fontFamily: _body,
          fontWeight: FontWeight.w700,
          fontSize: 11,
        ),
      ),
    ),
    // The same menu on tablets and web, on the left.
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: Colors.white,
      indicatorColor: KumpawColors.peach,
      selectedIconTheme: const IconThemeData(color: KumpawColors.ink),
      unselectedIconTheme: const IconThemeData(color: KumpawColors.inkSoft),
      selectedLabelTextStyle: _railLabel,
      unselectedLabelTextStyle: _railLabel,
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
      backgroundColor: KumpawColors.sun,
      foregroundColor: KumpawColors.ink,
      elevation: 2,
      shape: StadiumBorder(),
      extendedTextStyle: TextStyle(
        fontFamily: _body,
        fontWeight: FontWeight.w800,
        fontSize: 13.5,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: KumpawColors.ink,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
  );
}
