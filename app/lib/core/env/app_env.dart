import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../firebase_options.dart';
import '../../firebase_options_prod.dart';
import 'backend.dart';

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

/// The deployed AI service for each environment (api-spec.md).
///
/// These exist because for a long time they did not, and `AI_BASE_URL` was
/// required on every single run. The original reasoning — "the URL varies by
/// how the device reaches the dev box (physical iPhone → LAN IP, Android
/// emulator → `10.0.2.2`), so there is no safe default" — was right when the
/// service only ran on a laptop. Both environments now have permanent Cloud Run
/// URLs, and *that* is the safe default; the LAN-IP case is still served, as an
/// **override**, which is what it always was.
///
/// Baking these in is not a secret leak: they are public HTTPS endpoints whose
/// every route requires a Firebase ID token (`AUTH_ENABLED=true`).
///
/// Dev's primary is the Pi on berry (ADR-0032), reached through the
/// cloudflared tunnel; until that hostname exists every request falls back to
/// Modal within one DNS failure, remembered for a minute. Prod has no Pi yet:
/// the container holds a dev-project key only, so a prod token would get a real
/// 401 there, which is not a reason to fall back. Prod therefore keeps a single
/// URL until a prod Pi is accepted.
String defaultAiBaseUrlFor(AppEnv env) {
  return switch (env) {
    AppEnv.prod => 'https://pawid-ai-91690328901.asia-south1.run.app',
    AppEnv.dev => 'https://ai.snoutbook.in',
  };
}

/// Where [defaultAiBaseUrlFor] falls back to; empty means no fallback.
String defaultAiFallbackUrlFor(AppEnv env) {
  return switch (env) {
    AppEnv.prod => '',
    // Modal since 2026-11-16 (deploy/modal): the Google billing account closed
    // and Cloud Run went with it. Same service, same Supabase backend (sb34).
    AppEnv.dev => 'https://viraajrandhawa--snoutbook-ai.us-east.modal.run',
  };
}

/// Resolved build-time configuration — the single home for values that vary by
/// environment (coding-standards.md: no inline URLs or magic tunables).
///
/// **One define selects a whole environment.** `--dart-define=ENV=prod` picks
/// the prod Firebase project *and* the prod AI service. That total is the point:
/// on 2026-08-01 a prod build with `ENV` set and `AI_BASE_URL` unset registered
/// a dog into prod Firestore perfectly and then failed every scan with
/// "Something went wrong", because the AI client had an empty base URL. A
/// half-switched environment is worse than an unswitched one — it works far
/// enough to write real data before it breaks.
class EnvConfig {
  const EnvConfig({required this.env, required this.aiBaseUrl, this.aiFallbackUrl = ''});

  /// Reads configuration from the compile-time environment. Pure and
  /// side-effect-free so it is trivially testable without Firebase.
  factory EnvConfig.fromEnvironment() {
    const env = String.fromEnvironment('ENV', defaultValue: 'dev');
    const override = String.fromEnvironment('AI_BASE_URL');
    const fallback = String.fromEnvironment('AI_FALLBACK_URL');
    return resolve(AppEnv.fromName(env), baseOverride: override, fallbackOverride: fallback);
  }

  /// The pure part of [EnvConfig.fromEnvironment], for tests. An
  /// `AI_BASE_URL` override with no `AI_FALLBACK_URL` means one URL and no
  /// fallback, exactly as before ADR-0032: a laptop service on a LAN IP
  /// should fail loudly, not quietly answer from Modal. Only [supabase] builds
  /// get the default fallback: since sb34 Modal runs `BACKEND=supabase` like
  /// berry (ADR-0053), so a Firebase build's token would get a 401 there.
  static EnvConfig resolve(
    AppEnv env, {
    String baseOverride = '',
    String fallbackOverride = '',
    bool supabase = kSupabase,
  }) {
    return EnvConfig(
      env: env,
      aiBaseUrl: baseOverride.isEmpty ? defaultAiBaseUrlFor(env) : baseOverride,
      aiFallbackUrl: fallbackOverride.isNotEmpty
          ? fallbackOverride
          : (baseOverride.isEmpty && supabase ? defaultAiFallbackUrlFor(env) : ''),
    );
  }

  final AppEnv env;

  /// Base URL of the AI service (api-spec.md).
  ///
  /// Defaults to [env]'s deployed service. `--dart-define=AI_BASE_URL=...`
  /// overrides it for the cases that genuinely vary — a laptop-hosted service
  /// on a LAN IP, `10.0.2.2` from an Android emulator, or a candidate revision.
  /// Never empty: an empty base URL is a build that cannot scan.
  final String aiBaseUrl;

  /// Where requests go when [aiBaseUrl] fails (ADR-0032 § (b)): a connection
  /// error, a timeout or a 5xx, including the Pi's own 503 when it steps aside
  /// for the Minecraft server. Empty means no fallback. Set per flavor by
  /// [defaultAiFallbackUrlFor]; `--dart-define=AI_FALLBACK_URL=...` overrides.
  final String aiFallbackUrl;
}

/// The app's resolved environment configuration. Reads compile-time defines by
/// default; overridden in tests to pin an env without touching `--dart-define`
/// (the ADR-0016 provider-override seam). Firebase initialization and the AI
/// service client (both later work) will read this instead of touching
/// `String.fromEnvironment` directly.
final envConfigProvider = Provider<EnvConfig>((ref) {
  return EnvConfig.fromEnvironment();
});
