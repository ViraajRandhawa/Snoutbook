import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/auth_controller.dart';

/// SIGN-IN (S-02) placeholder. Real Google/email flows arrive in F-002; this
/// button drives the fake auth flow that proves the AsyncNotifier pattern.
class SignInScreen extends ConsumerWidget {
  const SignInScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('PawID'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: auth.isLoading
                  ? null
                  : () => ref.read(authControllerProvider.notifier).signIn(),
              child: const Text('Sign in'),
            ),
          ],
        ),
      ),
    );
  }
}
