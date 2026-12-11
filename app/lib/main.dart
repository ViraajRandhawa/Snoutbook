import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'core/env/app_env.dart';
import 'core/env/backend.dart';
import 'core/errors/crash_reporter.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/font_licenses.dart';
import 'core/widgets/notebook/notebook_paper.dart';
import 'data/auth/auth_repository.dart';
import 'data/auth/firebase_auth_repository.dart';
import 'data/supabase/legacy_claim.dart';
import 'data/supabase/native_google.dart';
import 'data/supabase/secure_session_storage.dart';
import 'data/supabase/supabase_auth_repository.dart';
import 'features/auth/application/auth_controller.dart';
import 'features/auth/application/signed_out.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Errors nobody caught, and failures only logged, go to the database's
  // app_errors (M41): Supabase builds, signed in; debug builds keep them on
  // the console. Installed first so start-up errors are caught too; until
  // Supabase is up, and while signed out, nothing is sent or counted, so a
  // repeat once signed in still goes.
  if (kSupabase && !kDebugMode) {
    installCrashHooks(CrashReporter(
      canSend: () => sb.Supabase.instance.client.auth.currentSession != null,
      send: (params) => sb.Supabase.instance.client
          .rpc<dynamic>('log_app_error', params: params)
          .timeout(const Duration(seconds: 10)),
    ));
  }
  configureNotebookFonts();
  // Which Firebase project this build talks to is decided here and nowhere
  // else, off the same `--dart-define=ENV` that picks the AI service URL
  // (app_env.dart). `AppEnv.fromName` resolves anything unrecognised to `dev`,
  // so a mistyped or missing define lands on the disposable project — never on
  // prod. Wired 2026-08-01; before that `AppEnv.prod` was a seam with nothing
  // behind it and every build, release included, ran against dev.
  LegacyClaim? claim;
  if (kSupabase) {
    // BACKEND=supabase (ADR-0049): Firebase only to claim the old account.
    await sb.Supabase.initialize(
      url: kSupabaseUrl,
      publishableKey: kSupabaseAnonKey,
      // The session in the Keychain / Keystore (security L2); the web keeps
      // the browser's storage.
      authOptions: sb.FlutterAuthClientOptions(
        localStorage: kIsWeb
            ? null
            : SecureSessionStorage(key: sessionKeyFor(kSupabaseUrl)),
      ),
    );
    if (kClaimFirebase) {
      claim = LegacyClaim(
        readLegacy: _firebaseAccount,
        session: SupabaseClaimSession(sb.Supabase.instance.client.auth),
        aiBaseUrl: EnvConfig.fromEnvironment().aiBaseUrl,
      );
      // Signed in: a few seconds before the first screen, so a quick claim is
      // in before anything is read. A slow one (berry down, a slow Firebase
      // token: up to ~30 s, every launch until it lands) no longer holds the
      // app; when it lands, the account is read again (M30). Signed out: the
      // sign-in screen doesn't wait for it (its note appears when the answer
      // does).
      final first = claim.run();
      if (sb.Supabase.instance.client.auth.currentSession != null) {
        var landed = false;
        await first.then((_) => landed = true).timeout(
              const Duration(seconds: 4),
              onTimeout: () => false,
            );
        if (!landed) _lateClaim = first;
      }
    }
  } else {
    await Firebase.initializeApp(options: firebaseOptionsFor(EnvConfig.fromEnvironment().env));
  }
  runApp(
    ProviderScope(
      overrides: [
        // REAL AUTH (2026-07-15, ADR-0018; comments since ADR-0021). Comments
        // are user-generated content: each must be attributable to a real,
        // stable uid, and `firestore.rules` enforces `authorId == request.auth.uid`. A demo
        // identity cannot satisfy that, so `FakeAuthRepository` is gone from the
        // app and survives only in tests.
        authRepositoryProvider.overrideWithValue(
          kSupabase
              ? SupabaseAuthRepository(
                  sb.Supabase.instance.client,
                  afterSignIn: claim?.afterSignIn,
                  google: nativeGoogleHere(
                      web: kGoogleWebClientId, ios: kGoogleIosClientId),
                )
              : FirebaseAuthRepository(FirebaseAuth.instance),
        ),
        legacyClaimProvider.overrideWithValue(claim),
        signedOutBrowsingProvider.overrideWithValue(kSupabase),
        if (kSupabase)
          sessionEndedProvider.overrideWithValue(sb
              .Supabase.instance.client.auth.onAuthStateChange
              .where((s) => s.event == sb.AuthChangeEvent.signedOut)),
      ],
      child: const PawIdApp(),
    ),
  );
}

/// The Firebase account this phone was signed into before the move, if any
/// (ADR-0049 § 8). Firebase Auth keeps it in the keychain; reading it costs no
/// request until its ID token is asked for.
Future<LegacyAccount?> _firebaseAccount() async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(options: firebaseOptionsFor(EnvConfig.fromEnvironment().env));
  }
  final u = await FirebaseAuth.instance
      .authStateChanges()
      .first
      .timeout(const Duration(seconds: 5), onTimeout: () => FirebaseAuth.instance.currentUser);
  if (u == null) return null;
  return LegacyAccount(
    anonymous: u.isAnonymous,
    providers: [for (final p in u.providerData) p.providerId],
    idToken: () => u.getIdToken(),
  );
}

/// An old account claimed after the first screen (M30): the account is read
/// again, so its name and dogs show without a restart.
Future<ClaimResult>? _lateClaim;

final _lateClaimProvider = Provider<void>((ref) {
  final pending = _lateClaim;
  if (pending == null) return;
  var gone = false;
  ref.onDispose(() => gone = true);
  pending.then((r) {
    if (!gone && r.outcome == ClaimOutcome.claimed) {
      ref.invalidate(authControllerProvider);
    }
  }).ignore();
});

/// Root of the Snoutbook app. Renders the `go_router` config, whose redirect is the
/// auth gate (frontend.md). Riverpod `ProviderScope` supplies all dependencies.
class PawIdApp extends ConsumerWidget {
  const PawIdApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(_lateClaimProvider);
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'Snoutbook',
      debugShowCheckedModeBanner: false,
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      themeMode: ThemeMode.system,
      // The grid paper sits behind every screen; scaffolds stay transparent.
      builder: (context, child) =>
          NotebookPaper(child: child ?? const SizedBox.shrink()),
      routerConfig: router,
    );
  }
}
