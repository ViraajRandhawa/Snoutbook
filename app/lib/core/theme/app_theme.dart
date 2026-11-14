import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'snout_tokens.dart';

/// Corner radii. TRANSITIONAL: still the cozy values; the notebook shapes
/// (2 pt photos, 4 pt buttons and fields, 14 pt sheet corners) land in step 3.
abstract final class AppRadius {
  static const card = 26.0;
  static const button = 20.0;
  static const field = 22.0;
  static const bubble = 22.0;
  static const chip = 999.0;
}

abstract final class AppSpace {
  static const xs = 6.0;
  static const s = 10.0;
  static const m = 16.0;
  static const l = 22.0;
  static const xl = 30.0;
}

/// TRANSITIONAL: the cozy shadow. The notebook has none except the taped photo;
/// removed in step 4 with the last usage.
const kCozyShadow = <BoxShadow>[
  BoxShadow(
    color: Color(0x14A9825F),
    blurRadius: 18,
    offset: Offset(0, 6),
  ),
];

/// The day-page theme (DESIGN-notebook.md). Used when the phone is in light mode.
ThemeData buildLightTheme() => _buildTheme(SnoutTokens.light);

/// The night-page theme. Used when the phone is in dark mode (ThemeMode.system).
ThemeData buildDarkTheme() => _buildTheme(SnoutTokens.dark);

/// Colours come only from [SnoutTokens]; nothing here hardcodes one.
ThemeData _buildTheme(SnoutTokens t) {
  final scheme = ColorScheme(
    brightness: t.brightness,
    primary: t.ink,
    onPrimary: t.onInk,
    primaryContainer: t.grid,
    onPrimaryContainer: t.ink,
    secondary: t.inkMuted,
    onSecondary: t.onInk,
    secondaryContainer: t.grid,
    onSecondaryContainer: t.ink,
    tertiary: t.highlighter,
    onTertiary: t.onHighlighter,
    tertiaryContainer: t.highlighter,
    onTertiaryContainer: t.onHighlighter,
    error: t.redPencil,
    onError: t.paper,
    errorContainer: t.grid,
    onErrorContainer: t.redPencil,
    surface: t.paper,
    onSurface: t.ink,
    surfaceContainerLowest: t.raised,
    surfaceContainerLow: t.raised,
    surfaceContainer: t.raised,
    surfaceContainerHigh: t.raised,
    surfaceContainerHighest: t.raised,
    onSurfaceVariant: t.inkMuted,
    outline: t.rule,
    outlineVariant: t.rule,
    shadow: t.ink,
    scrim: const Color(0x66000000),
    inverseSurface: t.ink,
    onInverseSurface: t.paper,
    inversePrimary: t.highlighter,
  );

  final base = ThemeData(colorScheme: scheme, useMaterial3: true);

  // TRANSITIONAL: still Nunito/Quicksand; step 2 swaps in the bundled notebook
  // faces. The colours are already the tokens.
  final text = GoogleFonts.nunitoTextTheme(base.textTheme).copyWith(
    displayLarge: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: t.ink),
    displayMedium: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: t.ink),
    displaySmall: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: t.ink),
    headlineLarge: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: t.ink),
    headlineMedium: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: t.ink),
    headlineSmall: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: t.ink),
    titleLarge: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: t.ink),
    titleMedium: GoogleFonts.quicksand(
        fontWeight: FontWeight.w600, color: t.ink),
  ).apply(bodyColor: t.ink, displayColor: t.ink);

  return base.copyWith(
    textTheme: text,
    scaffoldBackgroundColor: t.paper,
    extensions: [t],
    appBarTheme: AppBarTheme(
      centerTitle: false,
      backgroundColor: t.paper,
      surfaceTintColor: Colors.transparent,
      foregroundColor: t.ink,
      elevation: 0,
      titleTextStyle: GoogleFonts.quicksand(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: t.ink,
      ),
    ),
    cardTheme: CardThemeData(
      color: t.raised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: t.ink,
        foregroundColor: t.onInk,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.button),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        textStyle:
            GoogleFonts.quicksand(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: t.ink,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.button),
        ),
        side: BorderSide(color: t.rule, width: 1.5),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        textStyle:
            GoogleFonts.quicksand(fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: t.ink,
        textStyle:
            GoogleFonts.quicksand(fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.chip),
      ),
      side: BorderSide.none,
      backgroundColor: t.raised,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.raised,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.field),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.field),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.field),
        borderSide: BorderSide(color: t.ink, width: 2),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: t.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: t.raised,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: t.ink,
      contentTextStyle: GoogleFonts.nunito(color: t.onInk),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.button),
      ),
      behavior: SnackBarBehavior.floating,
    ),
    dividerTheme: DividerThemeData(color: t.rule, thickness: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: t.ink),
  );
}
