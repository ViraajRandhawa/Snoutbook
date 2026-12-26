import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/theme/snout_tokens.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/inset_group.dart' show PencilSeparator;
import '../../../core/widgets/notebook/highlighter.dart';
import '../../../data/auth/auth_repository.dart';
import '../../../data/supabase/legacy_claim.dart';
import '../application/auth_controller.dart';
import '../../../core/widgets/busy.dart';
import '../../auth/application/signed_out.dart';

/// SIGN-IN / WELCOME (S-02, F-002). Google first (least friction), then email,
/// with an account the only way in (ADR-0050). Every failure renders inline as
/// a human sentence — no dialog walls, no error codes (errors-and-logging.md).
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();

  /// The failure last drawn, so its address is filled in once.
  Object? _shown;

  /// The address that waits for its link is filled in.
  void _fillEmail(Object? error) {
    if (error is AuthFailure && error.email != null) _email.text = error.email!;
  }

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
          content: Text('Enter your email first.'),
        ),
      );
      return;
    }
    Object? failed;
    try {
      await ref.read(authControllerProvider.notifier).sendPasswordReset(email);
    } catch (e) {
      // The same message whether or not the address has an account: reset
      // must not reveal which do (security.md, no enumeration).
      failed = e;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(resetAnswer(failed))),
    );
  }

  Future<void> _resendConfirmation(String email) async {
    var message = 'Sent. Check your email.';
    try {
      await ref.read(authControllerProvider.notifier).resendConfirmation(email);
    } catch (_) {
      message = 'Sorry, we couldn’t send it. Try again in a few minutes.';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final auth = ref.watch(authControllerProvider);
    final pending = ref.watch(signInPendingProvider);
    final busy = auth.isLoading || pending != null;
    // The last failure is put away while the next attempt runs.
    final error = busy ? null : auth.error;
    if (error != _shown) {
      _shown = error;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fillEmail(error);
      });
    }
    final unconfirmed =
        error is AuthFailure && error.kind == AuthFailureKind.confirmEmail
            ? error.email
            : null;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Form(
              key: _formKey,
              child: ListView(
                // A failure is told at the top of the page: a new list
                // starts there.
                key: ValueKey(error != null),
                padding: const EdgeInsets.symmetric(
                    horizontal: 32, vertical: AppSpace.l),
                children: [
                  const SizedBox(height: AppSpace.l),
                  Center(
                    child: Icon(PhosphorIcons.dog(),
                        size: 56, color: context.snout.ink),
                  ),
                  const SizedBox(height: 18),
                  Center(
                    // The wordmark under a highlighter swipe (R9-10).
                    child: HighlighterSwipe(
                      active: true,
                      seed: 'wordmark',
                      child: Heading(Text('Snoutbook',
                          style: theme.textTheme.displaySmall)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: Text(
                      'Add community dogs and see who lives near you.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge
                          ?.copyWith(color: context.snout.inkMuted),
                    ),
                  ),
                  const SizedBox(height: AppSpace.l),
                  if (unconfirmed != null) ...[
                    ConfirmEmailNote(
                      email: unconfirmed,
                      onResend: () => _resendConfirmation(unconfirmed),
                    ),
                    const SizedBox(height: AppSpace.m),
                  ] else if (error != null) ...[
                    AuthErrorCard(error: error),
                    const SizedBox(height: AppSpace.m),
                  ] else
                    _EarlierSignInNote(claim: ref.watch(legacyClaimProvider)),
                  // Sign in with Apple, iOS only (guideline 4.8: required
                  // beside Google, at least as prominent). Black with the Apple
                  // logo, as Apple's button guidelines ask.
                  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) ...[
                    AsyncButton.filled(
                      busy: pending == SignInMethod.apple,
                      onPressed: busy
                          ? null
                          : () => ref
                              .read(authControllerProvider.notifier)
                              .signInWithApple(),
                      icon: Icon(PhosphorIcons.appleLogo(), size: 22),
                      // Apple's own look, not the pencil edge (R9-10).
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.black,
                        foregroundColor: Colors.white,
                        // Still Apple's button while it waits.
                        disabledBackgroundColor: Colors.black,
                        disabledForegroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(52),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.button),
                        ),
                        side: BorderSide.none,
                      ),
                      child: const Text('Sign in with Apple'),
                    ),
                    const SizedBox(height: AppSpace.s),
                  ],
                  // Google leads: the account most people already have (F-002
                  // risk note — email forms are where sign-ups go to die).
                  AsyncButton.outlined(
                    busy: pending == SignInMethod.google,
                    onPressed: busy
                        ? null
                        : () => ref
                            .read(authControllerProvider.notifier)
                            .signInWithGoogle(),
                    icon: const Text('G',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w700)),
                    // Google's plain outline, not the pencil edge (R9-10).
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.button),
                      ),
                      side: BorderSide(color: context.snout.rule, width: 1.5),
                    ),
                    child: const Text('Continue with Google'),
                  ),
                  if (pending == SignInMethod.google)
                    TextButton(
                      onPressed: () => ref
                          .read(authControllerProvider.notifier)
                          .cancelSignIn(),
                      child: const Text('Cancel'),
                    ),
                  const SizedBox(height: AppSpace.m),
                  Row(
                    children: [
                      const Expanded(child: PencilSeparator(seed: 'or-left')),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text('or',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: context.snout.inkMuted)),
                      ),
                      const Expanded(child: PencilSeparator(seed: 'or-right')),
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
                  AsyncButton.filled(
                    busy: pending == SignInMethod.email,
                    onPressed: busy ? null : _signInWithEmail,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    child: const Text('Sign in'),
                  ),
                  const SizedBox(height: 4),
                  OverflowBar(
                    alignment: MainAxisAlignment.spaceBetween,
                    children: [
                      AsyncButton.text(
                        onPressed: busy ? null : _resetPassword,
                        child: const Text('Forgot password?'),
                      ),
                      TextButton(
                        onPressed: busy ? null : () => context.push('/signup'),
                        child: const Text('Create account'),
                      ),
                    ],
                  ),
                  if (ref.watch(signedOutBrowsingProvider))
                    TextButton(
                      key: const Key('look-around'),
                      onPressed: busy ? null : () => context.go('/map'),
                      child: Text('Look around first',
                          style: TextStyle(color: context.snout.inkMuted)),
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
///
/// (The note below is the Supabase cutover build's: ADR-0049 § 8.)
class AuthErrorCard extends StatelessWidget {
  const AuthErrorCard({super.key, required this.error});

  final Object? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kind = error is AuthFailure
        ? (error! as AuthFailure).kind
        : AuthFailureKind.unknown;

    final (icon, message) = switch (kind) {
      // Named precisely, because the person reading it is almost certainly the
      // one who can fix it — a generic "something went wrong" would waste
      // their afternoon.
      AuthFailureKind.signInDisabled => (
          PhosphorIcons.plug(),
          'Sorry, this sign-in option isn’t available right now. Try another one.',
        ),
      AuthFailureKind.invalidCredentials => (
          PhosphorIcons.lockKey(),
          'That email and password don’t match.',
        ),
      AuthFailureKind.emailInUse => (
          PhosphorIcons.user(),
          'There’s already an account with that email. Sign in instead.',
        ),
      AuthFailureKind.weakPassword => (
          PhosphorIcons.lock(),
          'Passwords need at least 8 characters.',
        ),
      AuthFailureKind.invalidEmail => (
          PhosphorIcons.envelope(),
          'That doesn’t look like an email address.',
        ),
      // Cancelled never reaches state (controller resets), but the switch is
      // total so a future path can't fall through to a lie.
      AuthFailureKind.cancelled => (PhosphorIcons.info(), 'Sign-in was cancelled.'),
      AuthFailureKind.network => (
          PhosphorIcons.wifiSlash(),
          'Sorry, we couldn’t reach Snoutbook. Check your connection and try again.',
        ),
      // Only account deletion asks for a recent login, and that flow handles
      // this kind itself with its own re-auth screen. It cannot reach sign-in —
      // but the switch is total on purpose, so it gets an honest string rather
      // than a fall-through to "something went wrong signing in".
      AuthFailureKind.requiresRecentLogin => (
          PhosphorIcons.clock(),
          'Sign in again to continue.',
        ),
      AuthFailureKind.useEarlierSignIn => (
          PhosphorIcons.user(),
          'This phone’s Snoutbook account used '
              '${earlierSignInLabel((error! as AuthFailure).providers) ?? 'another sign-in'}. '
              'Sign in with that to keep your dogs.',
        ),
      // The sign-in screen shows its own card for this, with a resend.
      AuthFailureKind.confirmEmail => (
          PhosphorIcons.envelope(),
          'Open the link we emailed you, then sign in.',
        ),
      AuthFailureKind.tooSoon => (
          PhosphorIcons.clock(),
          'That was a bit quick. Wait a minute, then try again.',
        ),
      AuthFailureKind.unknown => (
          PhosphorIcons.warning(),
          'Sorry, something went wrong signing in. Try again.',
        ),
    };

    final t = context.snout;
    return Announced(Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: t.redPencil),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: t.redPencil, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: t.ink,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    ));
  }
}

/// "Check your email" after creating an account, or signing in before the
/// address is confirmed. Never says whether an account already existed.
class ConfirmEmailNote extends StatelessWidget {
  const ConfirmEmailNote(
      {super.key, required this.email, required this.onResend});

  final String email;
  final Future<void> Function() onResend;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    return Container(
      key: const Key('confirm-email-note'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: t.inkMuted),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(PhosphorIcons.envelope(), color: t.ink, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Check your email. Open the link we sent to $email, then '
                  'sign in here. Nothing there? If you’ve used Google or Apple '
                  'with this address, sign in that way.',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: t.ink, height: 1.4),
                ),
                AsyncButton.text(
                  onPressed: onResend,
                  child: const Text('Send it again'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The cutover build's welcome back: which sign-in brings this phone's old
/// account (and its dogs) over. Nothing outside that build.
class _EarlierSignInNote extends StatelessWidget {
  const _EarlierSignInNote({required this.claim});

  final LegacyClaim? claim;

  @override
  Widget build(BuildContext context) {
    final c = claim;
    if (c == null) return const SizedBox.shrink();
    return ValueListenableBuilder<ClaimResult?>(
      valueListenable: c.last,
      builder: (context, r, _) {
        final label =
            r?.outcome == ClaimOutcome.needsSignIn ? earlierSignInLabel(r!.providers) : null;
        if (label == null) return const SizedBox.shrink();
        final t = context.snout;
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.m),
          child: Container(
            key: const Key('earlier-sign-in-note'),
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: Border.all(color: t.inkMuted),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(PhosphorIcons.info(), color: t.ink, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Welcome back. Snoutbook has moved. Sign in with $label, as before, '
                    'to keep your dogs.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: t.ink,
                          height: 1.4,
                        ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// What "Forgot password?" says. Whether the address has an account is never
/// told; a request that never reached the server is, since then no email is
/// coming whoever asked (L16).
String resetAnswer(Object? error) =>
    error is AuthFailure && error.kind == AuthFailureKind.network
        ? 'We couldn’t connect, so no email was sent. Check your connection '
            'and try again.'
        : 'If that address has an account, a reset email is on its way.';
