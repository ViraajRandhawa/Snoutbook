import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'core/env/app_env.dart';
import 'core/env/backend.dart';
import 'core/errors/crash_reporter.dart';
import 'core/motion/phone_motion.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/font_licenses.dart';
import 'core/widgets/notebook/notebook_paper.dart';
import 'data/auth/auth_repository.dart';
import 'data/auth/firebase_auth_repository.dart';
import 'data/supabase/client.dart';
import 'data/supabase/legacy_claim.dart';
import 'data/supabase/native_google.dart';
import 'data/supabase/secure_session_storage.dart';
import 'data/supabase/supabase_auth_repository.dart';
import 'features/auth/application/auth_controller.dart';
import 'features/auth/application/email_link_handler.dart';
import 'features/auth/application/email_otp_signup.dart';
import 'features/auth/application/signed_out.dart';
import 'features/welcome/application/intro_seen.dart';

/// The whole start runs in a guarded zone, so an error that escapes every
/// other handler is still reported (the binding must be made in the same
/// zone as runApp).
void main() => runZonedGuarded(_main, reportZoneError);

Future<void> _main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Errors nobody caught, and failures only logged, go to the database's
  // app_errors (M41), signed in or not: Supabase release builds; debug
  // builds keep them on the console. Installed first so start-up errors are
  // caught too: each is kept on the phone and sent once Supabase is up
  // (start() below), or at the next launch.
  if (kSupabase && !kDebugMode) {
    installCrashHooks(CrashReporter(
      send: (params) => sb.Supabase.instance.client
          .rpc<dynamic>('log_app_error', params: params)
          .timeout(const Duration(seconds: 10)),
    ));
    try {
      final info = await PackageInfo.fromPlatform()
          .timeout(const Duration(seconds: 2));
      crashReporter?.setAppInfo(
        version: info.version,
        build: info.buildNumber,
      );
    } on Object {
      // Keep compile-time defaults (kAppVersion / kAppBuild).
    }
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
      httpClient: supabaseHttp(),
      // The session in the Keychain / Keystore (security L2); the web keeps
      // the browser's storage. On mobile, email_link_handler.dart consumes
      // com.snoutbook.app://login-callback links so supabase_flutter doesn't
      // race it (T11 PR 2).
      authOptions: sb.FlutterAuthClientOptions(
        detectSessionInUri: kIsWeb,
        localStorage: kIsWeb
            ? null
            : SecureSessionStorage(key: sessionKeyFor(kSupabaseUrl)),
      ),
    );
    unawaited(crashReporter?.start());
    if (kClaimFirebase) {
      final claimed = PrefsClaimStore();
      claim = LegacyClaim(
        store: claimed,
        // Known at once, so a phone that has moved over (or had nothing to
        // move) never sees "Finishing setup".
        done: await claimed.isDone(),
        readLegacy: _firebaseAccount,
        session: SupabaseClaimSession(sb.Supabase.instance.client.auth),
        aiBaseUrl: EnvConfig.fromEnvironment().aiBaseUrl,
      );
      // Started now, waited for by the router: a signed-in person sees
      // "Finishing setup" until it settles (claimGateProvider, M30), never a
      // splash that hangs (L20). Signed out, the sign-in screen's note
      // appears when the answer does.
      unawaited(claim.run());
    }
  } else {
    await Firebase.initializeApp(options: firebaseOptionsFor(EnvConfig.fromEnvironment().env));
  }
  final introSeen = await readIntroSeen();
  final pendingPassword = await readPendingPassword();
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
        introSeenProvider.overrideWith(() => IntroSeen(introSeen)),
        pendingPasswordProvider
            .overrideWith(() => PendingPassword(pendingPassword)),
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
    uid: u.uid,
    anonymous: u.isAnonymous,
    providers: [for (final p in u.providerData) p.providerId],
    // A disabled, deleted or signed-out old account never gives a token
    // again: null, so the claim gives up instead of asking forever. Other
    // errors (no network) are thrown and tried again.
    idToken: () async {
      try {
        return await u.getIdToken();
      } on FirebaseAuthException catch (e) {
        if (const {'user-disabled', 'user-not-found', 'user-token-expired', 'invalid-user-token'}
            .contains(e.code)) {
          return null;
        }
        rethrow;
      }
    },
  );
}

/// Root of the Snoutbook app. Renders the `go_router` config, whose redirect is the
/// auth gate (frontend.md). Riverpod `ProviderScope` supplies all dependencies.
class PawIdApp extends ConsumerWidget {
  const PawIdApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    ref.watch(emailLinkListenerProvider);
    // Reports name the screen by its route's pattern (/dog/:dogId), never
    // an id.
    crashReporter?.route = () => router.routerDelegate.currentConfiguration.fullPath;
    return MaterialApp.router(
      title: 'Snoutbook',
      debugShowCheckedModeBanner: false,
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      highContrastTheme: buildLightContrastTheme(),
      highContrastDarkTheme: buildDarkContrastTheme(),
      themeMode: ThemeMode.system,
      // The grid paper sits behind every screen; scaffolds stay transparent.
      builder: (context, child) => PhoneMotion(
          child: NotebookPaper(child: child ?? const SizedBox.shrink())),
      routerConfig: router,
    );
  }
}
