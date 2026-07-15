import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/auth/auth_repository.dart';
import '../application/auth_controller.dart';

/// SIGN-IN / WELCOME (S-02). The beta uses anonymous sign-in so a stranger can
/// start immediately; named Google/email accounts arrive with F-002.
class SignInScreen extends ConsumerWidget {
  const SignInScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final auth = ref.watch(authControllerProvider);

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            children: [
              const Spacer(flex: 3),
              Container(
                width: 96,
                height: 96,
                decoration: const BoxDecoration(
                  color: AppColors.honeySoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.pets_rounded,
                    size: 46, color: AppColors.honey),
              ),
              const SizedBox(height: 24),
              Text('PawID', style: theme.textTheme.displaySmall),
              const SizedBox(height: 8),
              Text(
                'A lasting identity for every community dog.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge
                    ?.copyWith(color: AppColors.mocha),
              ),
              const Spacer(flex: 3),
              if (auth.hasError) ...[
                _AuthError(error: auth.error),
                const SizedBox(height: AppSpace.m),
              ],
              const Spacer(),
              FilledButton(
                onPressed: auth.isLoading
                    ? null
                    : () => ref.read(authControllerProvider.notifier).signIn(),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(54),
                ),
                child: auth.isLoading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : Text(auth.hasError ? 'Try again' : 'Get started'),
              ),
              const SizedBox(height: 12),
              Text(
                'No account needed to try the beta.',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: AppColors.mocha),
              ),
              const Spacer(flex: 2),
            ],
          ),
        ),
      ),
    );
  }
}

/// Says what actually went wrong. Sign-in failure used to vanish into the
/// splash spinner; a stuck user with no message is a bug report we never get.
class _AuthError extends StatelessWidget {
  const _AuthError({required this.error});

  final Object? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kind = error is AuthFailure
        ? (error! as AuthFailure).kind
        : AuthFailureKind.unknown;

    final (emoji, message) = switch (kind) {
      // The expected state until TD-BETA-AUTH is repaid. Named precisely,
      // because the person reading it is almost certainly the one who can fix
      // it — and a generic "something went wrong" would waste their afternoon.
      AuthFailureKind.signInDisabled => (
          '🔌',
          'Sign-in isn’t switched on for this project yet. In the Firebase '
              'console: Authentication → Get started → Sign-in method → '
              'Anonymous → Enable. Then try again.',
        ),
      AuthFailureKind.network => (
          '📡',
          'Couldn’t reach PawID. Check your connection and try again.',
        ),
      AuthFailureKind.unknown => (
          '😵',
          'Something went wrong signing in. Please try again.',
        ),
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 18)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
