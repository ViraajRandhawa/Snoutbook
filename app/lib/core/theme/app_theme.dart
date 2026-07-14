import 'package:flutter/material.dart';

/// The app's single source of visual truth. A warm teal seed with rounded,
/// low-elevation surfaces — friendly and calm, suited to a community app.
ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF127E76),
    brightness: Brightness.light,
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: const AppBarTheme(centerTitle: false),
  );
}
