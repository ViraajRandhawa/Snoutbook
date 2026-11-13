import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/auth/auth_repository.dart';
import '../application/auth_controller.dart';

/// SIGN-IN / WELCOME (S-02, F-002). Google first (least friction), then email,
/// then the beta's guest path. Every failure renders inline as a human sentence
/// — no dialog walls, no error codes (errors-and-logging.md).
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signInWithEmail() async {
    if (!_formKey.currentState!.validate()) return;
    await ref
        .read(authControllerProvider.notifier)
        .signInWithEmail(_email.text, _password.text);
  }

  Future<void> _resetPassword() async {
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter your email above first, then tap reset.'),
        ),
      );
      return;
    }
    try {
      await ref.read(authControllerProvider.notifier).sendPasswordReset(email);
    } catch (_) {
      // Deliberately the same message either way: reset must not reveal which
      // addresses have accounts (security.md — no enumeration).
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'If that address has an account, a reset email is on its way.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final auth = ref.watch(authControllerProvider);
    final busy = auth.isLoading;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.symmetric(
                    horizontal: 32, vertical: AppSpace.l),
                children: [
                  const SizedBox(height: AppSpace.l),
                  Center(
                    child: Container(
                      width: 88,
                      height: 88,
                      decoration: const BoxDecoration(
                        color: AppColors.honeySoft,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.pets_rounded,
                          size: 42, color: AppColors.honey),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Center(
                    child: Text('Snoutbook', style: theme.textTheme.displaySmall),
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: Text(
                      'A lasting identity for every community dog.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge
                          ?.copyWith(color: AppColors.mocha),
                    ),
                  ),
                  const SizedBox(height: AppSpace.l),
                  if (auth.hasError) ...[
                    AuthErrorCard(error: auth.error),
                    const SizedBox(height: AppSpace.m),
                  ],
                  // Sign in with Apple, iOS only (guideline 4.8: required
                  // beside Google, at least as prominent). Black with the Apple
                  // logo, as Apple's button guidelines ask.
                  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) ...[
                    FilledButton.icon(
                      onPressed: busy
                          ? null
                          : () => ref
                              .read(authControllerProvider.notifier)
                              .signInWithApple(),
                      icon: const Icon(Icons.apple, size: 22),
                      label: const Text('Sign in with Apple'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.black,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(52),
                      ),
                    ),
                    const SizedBox(height: AppSpace.s),
                  ],
                  // Google leads: the account most people already have (F-002
                  // risk note — email forms are where sign-ups go to die).
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => ref
                            .read(authControllerProvider.notifier)
                            .signInWithGoogle(),
                    icon: const Text('G',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w700)),
                    label: const Text('Continue with Google'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                  ),
                  const SizedBox(height: AppSpace.m),
                  Row(
                    children: [
                      const Expanded(child: Divider()),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text('or',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: AppColors.mocha)),
                      ),
                      const Expanded(child: Divider()),
                    ],
                  ),
                  const SizedBox(height: AppSpace.m),
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) {
                      final email = v?.trim() ?? '';
                      if (email.isEmpty) return 'Enter your email';
                      if (!email.contains('@')) {
                        return 'That doesn’t look like an email address';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _password,
                    obscureText: true,
                    autofillHints: const [AutofillHints.password],
                    decoration: const InputDecoration(
                      labelText: 'Password',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) =>
                        (v == null || v.isEmpty) ? 'Enter your password' : null,
                    onFieldSubmitted: (_) => busy ? null : _signInWithEmail(),
                  ),
                  const SizedBox(height: AppSpace.m),
                  FilledButton(
                    onPressed: busy ? null : _signInWithEmail,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    child: busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : const Text('Sign in'),
                  ),
                  const SizedBox(height: 4),
                  OverflowBar(
                    alignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: busy ? null : _resetPassword,
                        child: const Text('Forgot password?'),
                      ),
                      TextButton(
                        onPressed: busy ? null : () => context.push('/signup'),
                        child: const Text('Create account'),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.m),
                  // The beta's zero-friction path survives F-002: trying Snoutbook
                  // must never require a form first.
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => ref
                            .read(authControllerProvider.notifier)
                            .signInAsGuest(),
                    child: Text(
                      auth.hasError
                          ? 'Try again as a guest'
                          : 'Continue without an account',
                      style: const TextStyle(color: AppColors.mocha),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Says what actually went wrong, in one human sentence. Sign-in failure used
/// to vanish into the splash spinner; a stuck user with no message is a bug
/// report we never get. Shared with the create-account screen (S-03).
class AuthErrorCard extends StatelessWidget {
  const AuthErrorCard({super.key, required this.error});

  final Object? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kind = error is AuthFailure
        ? (error! as AuthFailure).kind
        : AuthFailureKind.unknown;

    final (emoji, message) = switch (kind) {
      // Named precisely, because the person reading it is almost certainly the
      // one who can fix it — a generic "something went wrong" would waste
      // their afternoon.
      AuthFailureKind.signInDisabled => (
          '🔌',
          'That sign-in method isn’t switched on for this project yet. In the '
              'Firebase console: Authentication → Sign-in method → enable it '
              '(Anonymous, Email/Password, or Google). Then try again.',
        ),
      AuthFailureKind.invalidCredentials => (
          '🔑',
          'That email and password don’t match. Try again, or reset your '
              'password below.',
        ),
      AuthFailureKind.emailInUse => (
          '👋',
          'There’s already an account with that email — sign in instead.',
        ),
      AuthFailureKind.weakPassword => (
          '🔒',
          'Passwords need at least 8 characters.',
        ),
      AuthFailureKind.invalidEmail => (
          '✉️',
          'That doesn’t look like an email address — check it and try again.',
        ),
      // Cancelled never reaches state (controller resets), but the switch is
      // total so a future path can't fall through to a lie.
      AuthFailureKind.cancelled => ('🐾', 'Sign-in was cancelled.'),
      AuthFailureKind.network => (
          '📡',
          'Couldn’t reach Snoutbook. Check your connection and try again.',
        ),
      // Only account deletion asks for a recent login, and that flow handles
      // this kind itself with its own re-auth screen. It cannot reach sign-in —
      // but the switch is total on purpose, so it gets an honest string rather
      // than a fall-through to "something went wrong signing in".
      AuthFailureKind.requiresRecentLogin => (
          '⏳',
          'For your security, please sign in again to continue.',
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
