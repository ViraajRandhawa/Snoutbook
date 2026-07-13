import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router/app_router.dart';
import 'data/auth/auth_repository.dart';

void main() {
  runApp(
    ProviderScope(
      overrides: [
        // M0 skeleton uses an in-memory fake; F001-T2 swaps in the real
        // FirebaseAuthRepository here (nothing else changes).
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
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      routerConfig: router,
    );
  }
}
