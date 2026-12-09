import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'core/env/app_env.dart';
import 'core/env/backend.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/font_licenses.dart';
import 'core/widgets/notebook/notebook_paper.dart';
import 'data/auth/auth_repository.dart';
import 'data/auth/firebase_auth_repository.dart';
import 'data/supabase/legacy_claim.dart';
import 'data/supabase/supabase_auth_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
    await sb.Supabase.initialize(url: kSupabaseUrl, publishableKey: kSupabaseAnonKey);
    if (kClaimFirebase) {
      claim = LegacyClaim(
        readLegacy: _firebaseAccount,
        session: SupabaseClaimSession(sb.Supabase.instance.client.auth),
        aiBaseUrl: EnvConfig.fromEnvironment().aiBaseUrl,
      );
      // Before the first screen, so an old guest lands back on their dogs and
      // nothing is read for the empty account first.
      await claim.run(startGuest: true);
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
        //
        // !! THIS REQUIRES A HUMAN CONSOLE ACTION (TD-BETA-AUTH) !!
        // Until Anonymous sign-in is enabled on the Firebase project, sign-in
        // fails and the app holds at the sign-in screen — by design: failing
        // visibly beats a fake identity writing comments.
        //
        //   Firebase console → pawid-app-dev2 → Build → Authentication
        //   → Get started → Sign-in method → Anonymous → Enable → Save
        //
        // See docs/07-tracking/tech-debt.md (TD-BETA-AUTH) and
        // docs/05-planning/features/F-015-paw-pack-chats.md (F015-T8).
        authRepositoryProvider.overrideWithValue(
          kSupabase
              ? SupabaseAuthRepository(
                  sb.Supabase.instance.client,
                  afterSignIn: claim?.afterSignIn,
                )
              : FirebaseAuthRepository(FirebaseAuth.instance),
        ),
        legacyClaimProvider.overrideWithValue(claim),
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

/// Root of the Snoutbook app. Renders the `go_router` config, whose redirect is the
/// auth gate (frontend.md). Riverpod `ProviderScope` supplies all dependencies.
class PawIdApp extends ConsumerWidget {
  const PawIdApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
