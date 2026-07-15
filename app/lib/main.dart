import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'data/auth/auth_repository.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Firestore still needs a real Firebase app; only the sign-in method is faked.
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  runApp(
    ProviderScope(
      overrides: [
        // BETA DEMO MODE: a local demo identity stands in for real sign-in, so
        // the flow works without enabling a Firebase Auth provider. The real
        // FirebaseAuthRepository (data/auth/firebase_auth_repository.dart) is
        // ready to drop in here once anonymous auth is enabled on the project.
        // TODO(TD-BETA-AUTH): swap FakeAuthRepository → FirebaseAuthRepository.
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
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
