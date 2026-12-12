import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/text_limits.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/theme/app_theme.dart';
import '../application/auth_controller.dart';
import '../../../data/auth/auth_repository.dart' show AuthFailure, AuthFailureKind;
import 'sign_in_screen.dart' show AuthErrorCard;
import '../../../core/widgets/busy.dart';

/// CREATE ACCOUNT (S-03, F-002). Name + email + password (≥ 8 chars,
/// security.md § authentication). On success the router's auth redirect lands
/// on HOME — no navigation code here.
class CreateAccountScreen extends ConsumerStatefulWidget {
  const CreateAccountScreen({super.key});

  @override
  ConsumerState<CreateAccountScreen> createState() =>
      _CreateAccountScreenState();
}

class _CreateAccountScreenState extends ConsumerState<CreateAccountScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  /// An error from before this screen opened (a sign-in attempt) is not
  /// this screen's to show (L17).
  bool _tried = false;

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _tried = true);
    await ref.read(authControllerProvider.notifier).createAccount(
          displayName: _name.text.trim(),
          email: _email.text,
          password: _password.text,
        );
  }

  @override
  Widget build(BuildContext context) {
    // "Check your email" is told on the sign-in screen. Other failures stay
    // here, with what was typed, so it can be fixed and sent again (L17).
    ref.listen(authControllerProvider, (_, next) {
      final navigator = Navigator.of(context);
      final e = next.error;
      if (e is AuthFailure &&
          e.kind == AuthFailureKind.confirmEmail &&
          navigator.canPop()) {
        navigator.pop();
      }
    });
    final theme = Theme.of(context);
    final auth = ref.watch(authControllerProvider);
    final pending = ref.watch(signInPendingProvider);
    final busy = auth.isLoading || pending != null;

    return Scaffold(
      appBar: AppBar(title: const Text('Create account')),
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
                  Text(
                    'Your name is shown on dogs you register.',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: context.snout.inkMuted, height: 1.4),
                  ),
                  const SizedBox(height: AppSpace.l),
                  if (_tried && auth.hasError) ...[
                    AuthErrorCard(error: auth.error),
                    const SizedBox(height: AppSpace.m),
                  ],
                  TextFormField(
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    inputFormatters: const [RuneLimitFormatter(kMaxNameLength)],
                    autofillHints: const [AutofillHints.name],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Your name',
                      border: const OutlineInputBorder(),
                      counterText: runeCounterText(_name.text, kMaxNameLength),
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'A name is required'
                        : null,
                  ),
                  const SizedBox(height: 12),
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
                    autofillHints: const [AutofillHints.newPassword],
                    decoration: const InputDecoration(
                      labelText: 'Password',
                      helperText: 'At least 8 characters',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => (v == null || v.length < 8)
                        ? 'Passwords need at least 8 characters'
                        : null,
                    onFieldSubmitted: (_) => busy ? null : _submit(),
                  ),
                  const SizedBox(height: AppSpace.l),
                  AsyncButton.filled(
                    busy: pending == SignInMethod.create,
                    onPressed: busy ? null : _submit,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    child: const Text('Create account'),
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
