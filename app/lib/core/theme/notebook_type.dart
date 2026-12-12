import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'snout_tokens.dart';

/// The field-notebook type scale (DESIGN-notebook.md, "Type"): one display serif,
/// one sans for running text, one mono for labels and data.
///
/// The faces are bundled under assets/google_fonts/ and resolved by google_fonts
/// with runtime fetching switched off, so the app never needs the network to
/// draw text. Serif never goes below 20 pt; mono is for labels and data, never
/// sentences. Round 8 (spec §6) moves to iOS sizes: body 17, callout 15, large
/// title 34, label 12.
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

  return TextTheme(
    // dog name hero: the profile and the scan reveal.
    displayLarge: serif(44, height: 46 / 44),
    // display: dog names in sheets and cards.
    displayMedium: serif(34, height: 38 / 34),
    displaySmall: serif(34, height: 38 / 34),
    // large title: the screen's title in its content (My dogs, You, New dog).
    headlineLarge: serif(34, height: 38 / 34),
    headlineMedium: serif(34, height: 38 / 34),
    headlineSmall: serif(28, height: 32 / 28),
    // headline: row names and emphasis.
    titleLarge: sans(17, FontWeight.w600, height: 22 / 17),
    titleMedium: sans(17, FontWeight.w600, height: 22 / 17),
    titleSmall: sans(17, FontWeight.w600, height: 22 / 17),
    // body: all running text and comments.
    bodyLarge: sans(17, FontWeight.w400, height: 24 / 17),
    bodyMedium: sans(17, FontWeight.w400, height: 24 / 17),
    // callout: secondary lines under a row name.
    bodySmall: sans(15, FontWeight.w400, height: 20 / 15),
    // button: buttons.
    labelLarge: sans(15, FontWeight.w600, height: 1.2),
    // label: ledger labels, section heads, entry line (the caller upper-cases
    // the text; the style only tracks it, +6 %).
    labelMedium: mono(12, FontWeight.w500, letterSpacing: 0.72, height: 16 / 12),
    labelSmall: mono(12, FontWeight.w500, letterSpacing: 0.72, height: 16 / 12),
  ).apply(bodyColor: t.ink, displayColor: t.ink);
}

/// The note style: Instrument Serif Italic 20, empty states only.
TextStyle notebookNote(SnoutTokens t) => GoogleFonts.instrumentSerif(
      fontSize: 20,
      fontStyle: FontStyle.italic,
      color: t.inkMuted,
    );

/// The inline navigation-bar title: Instrument Serif 20/24, centred in the bar
/// once the large title has scrolled away.
TextStyle notebookNavTitle(SnoutTokens t) => GoogleFonts.instrumentSerif(
      fontSize: 20,
      height: 24 / 20,
      color: t.ink,
    );

/// The data style: IBM Plex Mono 12–14 for dog IDs, dates, counts, coordinates.
TextStyle notebookData(SnoutTokens t, {double size = 13}) =>
    GoogleFonts.ibmPlexMono(
      fontSize: size,
      fontWeight: FontWeight.w400,
      color: t.ink,
    );
