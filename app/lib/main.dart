import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'data/auth/auth_repository.dart';
import 'data/auth/firebase_auth_repository.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  runApp(
    ProviderScope(
      overrides: [
        // REAL AUTH (2026-07-15, ADR-0018). Paw Pack Chats is a user-generated
        // content surface: messages must be attributable to a real, stable uid,
        // and `firestore.rules` enforces `authorId == request.auth.uid`. A demo
        // identity cannot satisfy that, so `FakeAuthRepository` is gone from the
        // app and survives only in tests.
        //
        // !! THIS REQUIRES A HUMAN CONSOLE ACTION (TD-BETA-AUTH) !!
        // Until Anonymous sign-in is enabled on the Firebase project, sign-in
        // fails and the app holds at the sign-in screen — by design: failing
        // visibly beats a fake identity writing to a chat room.
        //
        //   Firebase console → pawid-app-dev2 → Build → Authentication
        //   → Get started → Sign-in method → Anonymous → Enable → Save
        //
        // See docs/07-tracking/tech-debt.md (TD-BETA-AUTH) and
        // docs/05-planning/features/F-015-paw-pack-chats.md (F015-T8).
        authRepositoryProvider.overrideWithValue(
          FirebaseAuthRepository(FirebaseAuth.instance),
        ),
      ],
      child: const PawIdApp(),
    ),
  );
}

/// Root of the PawID app. Renders the `go_router` config, whose redirect is the
/// auth gate (frontend.md). Riverpod `ProviderScope` supplies all dependencies.
class PawIdApp extends ConsumerWidget {
  const PawIdApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'PawID',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      routerConfig: router,
    );
  }
}
