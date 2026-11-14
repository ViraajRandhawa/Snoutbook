import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'snout_tokens.dart';

/// The field-notebook type scale (DESIGN-notebook.md, "Type"): one display serif,
/// one sans for running text, one mono for labels and data.
///
/// The faces are bundled under assets/google_fonts/ and resolved by google_fonts
/// with runtime fetching switched off, so the app never needs the network to
/// draw text. Serif never goes below 20 pt; mono is for labels and data, never
/// sentences; body is never below 16 pt.
TextTheme notebookTextTheme(SnoutTokens t) {
  TextStyle serif(double size, {double height = 1.0, FontStyle? style}) =>
      GoogleFonts.instrumentSerif(
        fontSize: size,
        height: height,
        color: t.ink,
        fontStyle: style,
      );

  TextStyle sans(double size, FontWeight weight, {double height = 1.45}) =>
      GoogleFonts.ibmPlexSans(
        fontSize: size,
        fontWeight: weight,
        height: height,
        color: t.ink,
      );

  TextStyle mono(double size, FontWeight weight,
          {double? letterSpacing, double height = 1.3}) =>
      GoogleFonts.ibmPlexMono(
        fontSize: size,
        fontWeight: weight,
        height: height,
        letterSpacing: letterSpacing,
        color: t.ink,
      );

  final display = serif(34);
  return TextTheme(
    // display: dog name on profile and match sheet.
    displayLarge: display,
    displayMedium: display,
    displaySmall: display,
    // title: screen titles (My dogs, You, Add dog).
    headlineLarge: serif(28, height: 1.05),
    headlineMedium: serif(28, height: 1.05),
    headlineSmall: serif(28, height: 1.05),
    // bodyStrong: row names and emphasis.
    titleLarge: sans(16, FontWeight.w600),
    titleMedium: sans(16, FontWeight.w600),
    titleSmall: sans(16, FontWeight.w600),
    // body: all running text and comments.
    bodyLarge: sans(16, FontWeight.w400),
    bodyMedium: sans(16, FontWeight.w400),
    bodySmall: sans(16, FontWeight.w400),
    // button: buttons.
    labelLarge: sans(15, FontWeight.w600, height: 1.2),
    // label: ledger labels, section heads, tab labels, entry line (the caller
    // upper-cases the text; the style only tracks it).
    labelMedium: mono(11, FontWeight.w500, letterSpacing: 0.66),
    labelSmall: mono(11, FontWeight.w500, letterSpacing: 0.66),
  ).apply(bodyColor: t.ink, displayColor: t.ink);
}

/// The note style: Instrument Serif Italic 20, empty states only.
TextStyle notebookNote(SnoutTokens t) => GoogleFonts.instrumentSerif(
      fontSize: 20,
      fontStyle: FontStyle.italic,
      color: t.inkMuted,
    );

/// The data style: IBM Plex Mono 12–14 for dog IDs, dates, counts, coordinates.
TextStyle notebookData(SnoutTokens t, {double size = 13}) =>
    GoogleFonts.ibmPlexMono(
      fontSize: size,
      fontWeight: FontWeight.w400,
      color: t.ink,
    );
