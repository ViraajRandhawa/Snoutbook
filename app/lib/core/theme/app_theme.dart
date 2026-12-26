import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../widgets/notebook/notebook_paper.dart';
import '../widgets/notebook/pencil.dart';
import '../widgets/notebook/pencil_input_border.dart';
import 'notebook_type.dart';
import 'snout_tokens.dart';

/// Corner radii (DESIGN-notebook.md, Shape): 2 pt photos, rows and tags, 4 pt
/// buttons and fields. Sheets take 14 pt top corners (see [_buildTheme]).
abstract final class AppRadius {
  static const card = 2.0; // photos, rows, skeletons
  static const button = 4.0;
  static const field = 4.0;
  static const bubble = 4.0;
  static const chip = 2.0; // ID tags
}

abstract final class AppSpace {
  static const xs = 6.0;
  static const s = 10.0;
  static const m = 16.0;
  static const l = 22.0;
  static const xl = 30.0;
}

/// The day-page theme (DESIGN-notebook.md). Used when the phone is in light mode.
ThemeData buildLightTheme() => _buildTheme(SnoutTokens.light);

/// The night-page theme. Used when the phone is in dark mode (ThemeMode.system).
ThemeData buildDarkTheme() => _buildTheme(SnoutTokens.dark);

/// Both again for a phone with Increase Contrast on.
ThemeData buildLightContrastTheme() => _buildTheme(SnoutTokens.lightStrong);
ThemeData buildDarkContrastTheme() => _buildTheme(SnoutTokens.darkStrong);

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

  final text = notebookTextTheme(t);

  // R9-10 (notes/r9-mockups/handdrawn.html): buttons, chips and fields are
  // drawn in pencil, here once so every screen gets them unchanged.
  BorderSide pencilSide(Set<WidgetState> states, {double width = 1.5}) =>
      BorderSide(
        color: states.contains(WidgetState.disabled) ? t.rule : t.ink,
        width: width,
      );
  PencilUnderlineInputBorder field(Color color, double width) =>
      PencilUnderlineInputBorder(
        borderSide: BorderSide(color: color, width: width),
      );

  return base.copyWith(
    textTheme: text,
    // Transparent: the grid paper behind the app shows through (main.dart).
    scaffoldBackgroundColor: Colors.transparent,
    extensions: [t],
    // One feel on both phones (spec §4): iOS push with the edge swipe-back,
    // each page on its own grid paper (R9-1).
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.iOS: NotebookPageTransitionsBuilder(),
        TargetPlatform.android: NotebookPageTransitionsBuilder(),
      },
    ),
    // The iOS bars, scroll glow-free bounce, in our fonts (spec G6).
    cupertinoOverrideTheme: NoDefaultCupertinoThemeData(
      brightness: t.brightness,
      primaryColor: t.ink,
      // Frosted paper once content scrolls under a bar; clear at rest.
      barBackgroundColor: t.paper.withValues(alpha: 0.92),
      scaffoldBackgroundColor: Colors.transparent,
      textTheme: CupertinoTextThemeData(
        primaryColor: t.ink,
        textStyle: text.bodyLarge,
        navTitleTextStyle: notebookNavTitle(t),
        navLargeTitleTextStyle: text.headlineLarge,
        navActionTextStyle: text.bodyLarge,
      ),
    ),
    appBarTheme: AppBarTheme(
      // iOS: the inline title sits centred (spec G6).
      centerTitle: true,
      // Clear over the grid at rest; plain paper once content scrolls under
      // it, so text never runs through the title (R9-1).
      backgroundColor: WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.scrolledUnder)
            ? t.paper
            : Colors.transparent,
      ),
      surfaceTintColor: Colors.transparent,
      // A clear bar can't tell the status bar which icons show on the
      // paper, so say it: dark icons by day, light by night.
      systemOverlayStyle: t.brightness == Brightness.light
          ? SystemUiOverlayStyle.dark
          : SystemUiOverlayStyle.light,
      foregroundColor: t.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: notebookNavTitle(t),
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
    // Primary: the clean highlighter fill (onHighlighter on it is 8.9:1)
    // inside a pencil edge. Secondary: no box, only the pencil loop.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: t.highlighter,
        foregroundColor: t.onHighlighter,
        shape: const PencilRRectBorder(radius: 12, seed: 'btn'),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        textStyle: text.labelLarge,
      ).copyWith(side: WidgetStateProperty.resolveWith(pencilSide)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: t.ink,
        shape: const PencilRRectBorder(radius: 12, seed: 'btn-sec'),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        textStyle: text.labelLarge,
      ).copyWith(
        side: WidgetStateProperty.resolveWith(
          (states) => pencilSide(states, width: 1.6),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: t.ink,
        textStyle: text.labelLarge,
      ),
    ),
    // Unselected: a muted pencil loop, no box. Selected: the ink fill with
    // light text (Vortex, R9-10: readable on the ink) and a tick.
    chipTheme: ChipThemeData(
      shape: const PencilRRectBorder(radius: 8, seed: 'chip'),
      side: WidgetStateBorderSide.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? BorderSide(color: t.rule, width: 1.2)
            : states.contains(WidgetState.selected)
                ? BorderSide(color: t.ink, width: 1.5)
                : BorderSide(color: t.inkMuted, width: 1.2),
      ),
      color: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? t.ink : Colors.transparent,
      ),
      // The colour resolves by state, not the whole style: Flutter's chip looks
      // only at labelStyle.color, so a WidgetStateTextStyle left the label with
      // no colour (white on paper) and no font.
      labelStyle: (text.labelLarge ?? const TextStyle()).copyWith(
        color: WidgetStateColor.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? t.onInk : t.ink,
        ),
      ),
      checkmarkColor: t.onInk,
      showCheckmark: true,
    ),
    // A line on the page, no box: two pencil passes under the text.
    inputDecorationTheme: InputDecorationTheme(
      filled: false,
      contentPadding: const EdgeInsets.fromLTRB(2, 14, 2, 12),
      border: field(t.inkMuted, 1.4),
      enabledBorder: field(t.inkMuted, 1.4),
      focusedBorder: field(t.ink, 1.8),
      errorBorder: field(t.tomatoInk, 1.6),
      focusedErrorBorder: field(t.tomatoInk, 1.8),
      disabledBorder: field(t.rule, 1.2),
      labelStyle: text.labelSmall?.copyWith(color: t.inkMuted),
      floatingLabelStyle: text.labelSmall?.copyWith(color: t.ink),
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
      showDragHandle: true,
      dragHandleColor: t.ink.withValues(alpha: 0.3),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: t.ink,
      contentTextStyle: text.bodyLarge?.copyWith(color: t.onInk),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.button),
      ),
      behavior: SnackBarBehavior.floating,
    ),
    dividerTheme: DividerThemeData(color: t.rule, thickness: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: t.ink),
  );
}
