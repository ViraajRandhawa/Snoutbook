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
  if (kSupabase) {
    // BACKEND=supabase (ADR-0049): no Firebase at all in this build.
    await sb.Supabase.initialize(url: kSupabaseUrl, publishableKey: kSupabaseAnonKey);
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
              ? SupabaseAuthRepository(sb.Supabase.instance.client)
              : FirebaseAuthRepository(FirebaseAuth.instance),
        ),
      ],
      child: const PawIdApp(),
    ),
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
