import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../firebase_options.dart';
import '../../firebase_options_prod.dart';

/// The app's marketing version, shown on the settings screen so a tester can
/// say *which* build they are describing.
///
/// Kept in step with `pubspec.yaml`'s `version:` by hand. That is a real
/// duplication, chosen over adding `package_info_plus` for one string
/// (dependencies.md rule 1: a dependency needs to earn its place). A release
/// bumps both — ADR-0015's versioning step names this file.
const kAppVersion = '1.0.0';

/// The build-time environment the app was compiled for, selected by
/// `--dart-define=ENV=dev|prod` (environments-and-secrets.md). Everything that
/// differs between the two Firebase projects — Firebase options, the AI service
/// base URL — keys off this single value.
enum AppEnv {
  dev,
  prod;

  /// Resolves the `ENV` string to an [AppEnv]. An unrecognised or empty value
  /// resolves to [AppEnv.dev] on purpose: config fails safe toward the
  /// disposable dev project, never toward prod.
  static AppEnv fromName(String name) {
    return switch (name) {
      'prod' => AppEnv.prod,
      _ => AppEnv.dev,
    };
  }

  bool get isProd => this == AppEnv.prod;
}

/// The Firebase project this build talks to, resolved from [AppEnv].
///
/// This is the seam F001-T2 described and left empty until 2026-08-01: before
/// it existed, `main.dart` hard-wired the dev options, so a *release* build
/// signed for the App Store would still have written every real user's dogs
/// into `pawid-app-dev2`. Selecting here rather than at the call site keeps the
/// two option classes interchangeable and the choice in one place.
FirebaseOptions firebaseOptionsFor(AppEnv env) {
  return switch (env) {
    AppEnv.prod => ProdFirebaseOptions.currentPlatform,
    AppEnv.dev => DefaultFirebaseOptions.currentPlatform,
  };
}

/// Resolved build-time configuration — the single home for values that vary by
/// environment (coding-standards.md: no inline URLs or magic tunables).
///
/// Firebase options are selected off [env] once `flutterfire configure` has
/// generated `firebase_options_{dev,prod}.dart` — that half of F001-T2 is
/// blocked on the Firebase projects existing. This class is that seam's stable
/// input.
class EnvConfig {
  const EnvConfig({required this.env, required this.aiBaseUrl});

  /// Reads configuration from the compile-time environment. Pure and
  /// side-effect-free so it is trivially testable without Firebase.
  factory EnvConfig.fromEnvironment() {
    return EnvConfig(
      env: AppEnv.fromName(
        const String.fromEnvironment('ENV', defaultValue: 'dev'),
      ),
      aiBaseUrl: const String.fromEnvironment('AI_BASE_URL'),
    );
  }

  final AppEnv env;

  /// Base URL of the AI service (api-spec.md), supplied per-device via
  /// `--dart-define=AI_BASE_URL=...`. It varies by how the device reaches the
  /// dev box (physical iPhone → LAN IP, Android emulator → `10.0.2.2`), so
  /// there is no safe default: it is empty until the AI client (a later
  /// feature) needs it and a run supplies it. See environments-and-secrets.md.
  final String aiBaseUrl;
}

/// The app's resolved environment configuration. Reads compile-time defines by
/// default; overridden in tests to pin an env without touching `--dart-define`
/// (the ADR-0016 provider-override seam). Firebase initialization and the AI
/// service client (both later work) will read this instead of touching
/// `String.fromEnvironment` directly.
final envConfigProvider = Provider<EnvConfig>((ref) {
  return EnvConfig.fromEnvironment();
});
