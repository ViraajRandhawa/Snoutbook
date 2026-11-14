import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_colors.dart';
import 'snout_tokens.dart';

/// Corner radii. Cosiness is mostly geometry: nothing in this app has a sharp
/// corner, and the radii are large enough to read as "soft" rather than
/// "slightly rounded rectangle".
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

/// A soft, low, warm shadow. Cards float a millimetre above the paper rather
/// than casting Material's grey drop shadow, which reads cold on cream.
const kCozyShadow = <BoxShadow>[
  BoxShadow(
    color: Color(0x14A9825F),
    blurRadius: 18,
    offset: Offset(0, 6),
  ),
];

/// The app's single source of visual truth.
///
/// Cozy identity (2026-07-15): warm cream ground, honey-amber primary, rounded
/// type (Quicksand headings / Nunito body), generous radii, no hard shadows.
/// Colours live in [AppColors]; nothing outside this file should hardcode one.
ThemeData buildAppTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.light,
    primary: AppColors.honey,
    onPrimary: Colors.white,
    primaryContainer: AppColors.honeySoft,
    onPrimaryContainer: AppColors.cocoa,
    secondary: AppColors.sage,
    onSecondary: Colors.white,
    secondaryContainer: AppColors.sageSoft,
    onSecondaryContainer: AppColors.cocoa,
    tertiary: AppColors.blush,
    onTertiary: Colors.white,
    tertiaryContainer: AppColors.blushSoft,
    onTertiaryContainer: AppColors.cocoa,
    error: AppColors.danger,
    onError: Colors.white,
    errorContainer: Color(0xFFFFDAD5),
    onErrorContainer: Color(0xFF5C1A12),
    surface: AppColors.cream,
    onSurface: AppColors.cocoa,
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: AppColors.biscuit,
    surfaceContainer: Color(0xFFFDF1E5),
    surfaceContainerHigh: AppColors.oat,
    surfaceContainerHighest: AppColors.oat,
    onSurfaceVariant: AppColors.mocha,
    outline: AppColors.sand,
    outlineVariant: Color(0xFFF0E2D2),
    shadow: Color(0x22A9825F),
    scrim: Color(0x66000000),
    inverseSurface: AppColors.cocoa,
    onInverseSurface: AppColors.cream,
    inversePrimary: AppColors.honeySoft,
  );

  final base = ThemeData(colorScheme: scheme, useMaterial3: true);

  // Nunito for reading, Quicksand for the friendly headline voice. If the font
  // fetch fails (offline first launch), Flutter falls back to the system font —
  // the app looks plainer, never broken.
  final text = GoogleFonts.nunitoTextTheme(base.textTheme).copyWith(
    displayLarge: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: AppColors.cocoa),
    displayMedium: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: AppColors.cocoa),
    displaySmall: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: AppColors.cocoa),
    headlineLarge: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: AppColors.cocoa),
    headlineMedium: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: AppColors.cocoa),
    headlineSmall: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: AppColors.cocoa),
    titleLarge: GoogleFonts.quicksand(
        fontWeight: FontWeight.w700, color: AppColors.cocoa),
    titleMedium: GoogleFonts.quicksand(
        fontWeight: FontWeight.w600, color: AppColors.cocoa),
  ).apply(bodyColor: AppColors.cocoa, displayColor: AppColors.cocoa);

  return base.copyWith(
    textTheme: text,
    scaffoldBackgroundColor: AppColors.cream,
    extensions: const [SnoutTokens.cozy],
    appBarTheme: AppBarTheme(
      centerTitle: false,
      backgroundColor: AppColors.cream,
      surfaceTintColor: Colors.transparent,
      foregroundColor: AppColors.cocoa,
      elevation: 0,
      titleTextStyle: GoogleFonts.quicksand(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: AppColors.cocoa,
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.biscuit,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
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
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.button),
        ),
        side: const BorderSide(color: AppColors.sand, width: 1.5),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        textStyle:
            GoogleFonts.quicksand(fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        textStyle:
            GoogleFonts.quicksand(fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.chip),
      ),
      side: BorderSide.none,
      backgroundColor: AppColors.oat,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.oat,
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
        borderSide: const BorderSide(color: AppColors.honey, width: 2),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.biscuit,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.biscuit,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.cocoa,
      contentTextStyle: GoogleFonts.nunito(color: AppColors.cream),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.button),
      ),
      behavior: SnackBarBehavior.floating,
    ),
    dividerTheme: const DividerThemeData(color: AppColors.sand, thickness: 1),
    progressIndicatorTheme:
        const ProgressIndicatorThemeData(color: AppColors.honey),
  );
}
