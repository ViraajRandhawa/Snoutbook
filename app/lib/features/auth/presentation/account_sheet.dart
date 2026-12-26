import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/text_limits.dart';
import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/busy.dart';
import '../../../core/widgets/heading.dart';
import '../../../data/auth/auth_repository.dart';
import '../../../data/users/age_confirmation_repository.dart';
import '../application/auth_controller.dart';
import '../application/claim_gate.dart';
import '../application/email_otp_signup.dart';
import '../application/signed_out.dart';
import 'age_gate_screen.dart';
import 'finishing_setup_screen.dart';
import 'set_password_screen.dart';
import 'sign_in_screen.dart' show AuthErrorCard, ConfirmEmailNote, resetAnswer;

/// Before anything that needs an account: true when the person may go on.
/// Signed out, a sheet over the page offers Apple, Google or email (and the
/// 18+ question), and the caller carries on where it was. [toDo] finishes
/// "Create an account to …".
Future<bool> requireAccount(BuildContext context, String toDo) async {
  final container = ProviderScope.containerOf(context, listen: false);
  // Without signed-out browsing the router lets nobody get this far.
  if (!container.read(signedOutBrowsingProvider)) return true;
  if (container.read(currentUserProvider) != null) return true;
  final inPlace = container.read(signingInPlaceProvider.notifier)..set(true);
  try {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.92,
        child: AccountSheet(toDo: toDo),
      ),
    );
  } finally {
    container.read(authControllerProvider.notifier)
      ..cancelSignIn()
      ..clearError();
    // Signed in but closed before the 18+ answer: the router asks next.
    inPlace.set(false);
  }
  final user = container.read(currentUserProvider);
  if (user == null) return false;
  // Not before the old app's account has moved over (M30): the router shows
  // Finishing setup.
  if (container.read(claimGateProvider) != ClaimGate.settled) return false;
  if (container.read(pendingPasswordProvider)) return false;
  return container.read(ageConfirmedProvider(user.uid)).value == true;
}

class AccountSheet extends ConsumerStatefulWidget {
  const AccountSheet({super.key, required this.toDo});

  final String toDo;

  @override
  ConsumerState<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends ConsumerState<AccountSheet> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _create = true;
  bool _closing = false;

  /// How many answers there were: each starts a new list, at its top.
  int _answers = 0;

  /// What "Forgot password?" answered.
  String? _note;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  /// All done: the sheet goes, whatever may have opened on top of it.
  void _close() {
    if (_closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null) return;
      final navigator = Navigator.of(context);
      route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _note = null);
    final auth = ref.read(authControllerProvider.notifier);
    await (_create
        ? auth.createAccount(
            displayName: _name.text.trim(),
            email: _email.text,
            password: _password.text)
        : auth.signInWithEmail(_email.text, _password.text));
  }

  Future<void> _reset() async {
    final email = _email.text.trim();
    if (!email.contains('@')) {
      setState(() => _note = 'Enter your email first.');
      return;
    }
    Object? failed;
    try {
      await ref.read(authControllerProvider.notifier).sendPasswordReset(email);
    } catch (e) {
      // The same answer with or without an account: it must not say who has
      // one.
      failed = e;
    }
    if (!mounted) return;
    setState(() => _note = resetAnswer(failed));
  }

  @override
  Widget build(BuildContext context) {
    const waiting = Loading(child: Center(child: CircularProgressIndicator()));
    final user = ref.watch(currentUserProvider);
    if (user != null) {
      // The old app's account moves over before the 18+ answer is written
      // (M30).
      if (ref.watch(claimGateProvider) != ClaimGate.settled) {
        return const FinishingSetupScreen();
      }
      // The link in the mail was opened while the sheet is up.
      if (ref.watch(pendingPasswordProvider)) return const SetPasswordScreen();
      final age = ref.watch(ageConfirmedProvider(user.uid));
      if (age.value == true) {
        _close();
        return waiting;
      }
      return age.hasValue ? const AgeGateScreen() : waiting;
    }

    ref.listen(authControllerProvider, (_, next) {
      final e = next.error;
      if (e == null) return;
      setState(() {
        // The answer is told at the top, which typing has scrolled away.
        // Scrolling there isn't enough: the note's own height moves the list.
        _answers++;
        // An address waiting for its link: the next step is signing in.
        if (e is AuthFailure && e.kind == AuthFailureKind.confirmEmail) {
          _create = false;
        }
      });
    });
    final theme = Theme.of(context);
    final auth = ref.watch(authControllerProvider);
    final pending = ref.watch(signInPendingProvider);
    final busy = pending != null;
    final error = busy ? null : auth.error;
    final unconfirmed =
        error is AuthFailure && error.kind == AuthFailureKind.confirmEmail
            ? error.email
            : null;
    final controller = ref.read(authControllerProvider.notifier);
    String? emailRule(String? v) =>
        (v ?? '').contains('@') ? null : 'Enter your email';

    return Scaffold(
      body: Form(
        key: _formKey,
        child: ListView(
          key: ValueKey(_answers),
          padding: EdgeInsets.fromLTRB(
              24, 24, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
          children: [
            Heading(Text('Create an account to ${widget.toDo}',
                key: const Key('account-sheet-title'),
                style: theme.textTheme.titleLarge)),
            const SizedBox(height: AppSpace.m),
            if (unconfirmed != null) ...[
              ConfirmEmailNote(
                email: unconfirmed,
                onResend: () => controller.resendConfirmation(unconfirmed),
              ),
              const SizedBox(height: AppSpace.m),
            ] else if (error != null) ...[
              AuthErrorCard(error: error),
              const SizedBox(height: AppSpace.m),
            ],
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) ...[
              AsyncButton.filled(
                busy: pending == SignInMethod.apple,
                onPressed: busy ? null : controller.signInWithApple,
                icon: Icon(PhosphorIcons.appleLogo(), size: 22),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.black,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: Colors.black,
                  disabledForegroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(52),
                  side: BorderSide.none,
                ),
                child: const Text('Sign in with Apple'),
              ),
              const SizedBox(height: AppSpace.s),
            ],
            AsyncButton.outlined(
              busy: pending == SignInMethod.google,
              onPressed: busy ? null : controller.signInWithGoogle,
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52)),
              child: const Text('Continue with Google'),
            ),
            if (pending == SignInMethod.google)
              TextButton(
                  onPressed: controller.cancelSignIn,
                  child: const Text('Cancel')),
            const SizedBox(height: AppSpace.m),
            if (_create) ...[
              TextFormField(
                controller: _name,
                inputFormatters: const [RuneLimitFormatter(kMaxNameLength)],
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                    labelText: 'Your name',
                    counterText: runeCounterText(_name.text, kMaxNameLength)),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'A name is required' : null,
              ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'Email'),
              validator: emailRule,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _password,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'Password',
                helperText: _create ? 'At least 8 characters' : null,
                helperMaxLines: 3,
                errorMaxLines: 4,
              ),
              validator: (v) => (v ?? '').length < (_create ? 8 : 1)
                  ? (_create
                      ? 'Passwords need at least 8 characters'
                      : 'Enter your password')
                  : null,
            ),
            const SizedBox(height: AppSpace.m),
            AsyncButton.filled(
              buttonKey: const Key('account-sheet-submit'),
              busy: pending == SignInMethod.create ||
                  pending == SignInMethod.email,
              onPressed: busy ? null : _submit,
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52)),
              child: Text(_create ? 'Create account' : 'Sign in'),
            ),
            if (_note != null) ...[
              const SizedBox(height: AppSpace.s),
              Text(_note!,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: context.snout.inkMuted)),
            ],
            if (!_create)
              AsyncButton.text(
                  onPressed: busy ? null : _reset,
                  child: const Text('Forgot password?')),
            TextButton(
              key: const Key('account-sheet-mode'),
              onPressed: busy ? null : () => setState(() => _create = !_create),
              child: Text(_create
                  ? 'I already have an account'
                  : 'Create a new account'),
            ),
          ],
        ),
      ),
    );
  }
}
