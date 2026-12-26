import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/large_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/busy.dart';
import '../../../data/auth/auth_repository.dart';
import '../application/auth_controller.dart';
import '../application/email_otp_signup.dart';
import '../application/signed_out.dart';

/// Shown right after a person opens their email sign-up link in the app (T11):
/// asks them to set a password inside Snoutbook instead of on the website.
class SetPasswordScreen extends ConsumerStatefulWidget {
  const SetPasswordScreen({super.key});

  @override
  ConsumerState<SetPasswordScreen> createState() => _SetPasswordScreenState();
}

class _SetPasswordScreenState extends ConsumerState<SetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _again = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate() || _busy) return;
    final otp = ref.read(emailOtpAuthProvider);
    if (otp == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await otp.setPassword(_password.text);
      await ref.read(pendingPasswordProvider.notifier).set(false);
      // In the account sheet the next step takes this one's place.
      if (mounted && !ref.read(signingInPlaceProvider)) context.go('/');
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = switch (e) {
            AuthFailure(kind: AuthFailureKind.weakPassword) =>
              'That password is too easy to guess. Choose a different one.',
            AuthFailure(kind: AuthFailureKind.network) =>
              'Couldn’t save your password. Check your connection and try again.',
            _ => 'Couldn’t save your password. Try again, or sign out and ask '
                'for a new link.',
          };
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Set a password')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 32, vertical: AppSpace.l),
                children: [
                  Text(
                    'Email confirmed. Choose a password so you can sign in anytime.',
                    style: theme.textTheme.bodyMedium?.copyWith(color: t.inkMuted),
                  ),
                  const SizedBox(height: AppSpace.l),
                  if (_error != null) ...[
                    Announced(Text(_error!, key: const Key('set-password-error'),
                        style: theme.textTheme.bodySmall?.copyWith(color: t.tomatoInk))),
                    const SizedBox(height: AppSpace.m),
                  ],
                  TextFormField(
                    key: const Key('set-password-field'),
                    controller: _password,
                    obscureText: true,
                    autofillHints: const [AutofillHints.newPassword],
                    decoration: const InputDecoration(
                      labelText: 'Password',
                      helperText: 'At least 8 characters',
                      helperMaxLines: 3,
                      errorMaxLines: 4,
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => (v == null || v.length < 8)
                        ? 'Passwords need at least 8 characters'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('set-password-again'),
                    controller: _again,
                    obscureText: true,
                    autofillHints: const [AutofillHints.newPassword],
                    decoration: const InputDecoration(
                      label: FieldWords('Confirm password'),
                      errorMaxLines: 4,
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => v != _password.text ? 'Passwords don’t match' : null,
                    onFieldSubmitted: (_) => _submit(),
                  ),
                  const SizedBox(height: AppSpace.l),
                  AsyncButton.filled(
                    buttonKey: const Key('set-password-save'),
                    busy: _busy,
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    child: const Text('Continue'),
                  ),
                  const SizedBox(height: AppSpace.s),
                  // The router keeps them on this page, after a restart too.
                  TextButton(
                    key: const Key('set-password-sign-out'),
                    onPressed: _busy
                        ? null
                        : () => unawaited(
                            ref.read(authControllerProvider.notifier).signOut()),
                    child: const Text('Sign out'),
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
