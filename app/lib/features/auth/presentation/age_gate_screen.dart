import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/legal/legal_links.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/pencil_checkbox.dart';
import '../../../data/users/age_confirmation_repository.dart';
import '../../shell/application/policy_notice.dart';
import '../application/auth_controller.dart';

/// "I'm 18 or older", asked once per account after sign-in, before anything
/// else (launch-compliance row 21; owner's ruling 2026-11-16). The router sends
/// every signed-in person here until [ageConfirmedProvider] says yes, so
/// accounts made before this screen existed are asked once too.
///
/// It is also where people agree to the terms (launch-compliance row 2).
class AgeGateScreen extends ConsumerStatefulWidget {
  const AgeGateScreen({super.key});

  @override
  ConsumerState<AgeGateScreen> createState() => _AgeGateScreenState();
}

class _AgeGateScreenState extends ConsumerState<AgeGateScreen> {
  bool _ticked = false;
  bool _busy = false;

  Future<void> _continue() async {
    final uid = ref.read(currentUserProvider)?.uid;
    if (uid == null) return;
    setState(() => _busy = true);
    try {
      await ref.read(ageConfirmationRepositoryProvider).confirm(uid);
      // Continuing accepts the policy as it is now, so there is no change to
      // tell this person of. A screen that has gone has nothing to hold it.
      if (!mounted) return;
      await ref.read(policyNoticeProvider.notifier).seen(uid);
      if (!mounted) return;
      // The router listens to this and moves on to the app.
      ref.invalidate(ageConfirmedProvider(uid));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('That didn’t save. Please try again.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted =
        theme.textTheme.bodyMedium?.copyWith(color: context.snout.inkMuted);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              padding: const EdgeInsets.symmetric(
                  horizontal: 32, vertical: AppSpace.l),
              children: [
                const SizedBox(height: AppSpace.l),
                Center(
                  child: Icon(PhosphorIcons.dog(),
                      size: 56, color: context.snout.ink),
                ),
                const SizedBox(height: 18),
                Heading(Text('Confirm your age',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium)),
                const SizedBox(height: AppSpace.s),
                Text(
                  'Snoutbook may be used only by persons aged 18 or over.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge
                      ?.copyWith(color: context.snout.inkMuted),
                ),
                const SizedBox(height: AppSpace.l),
                // A pencil box with a drawn tick (R9-10).
                PencilCheckRow(
                  value: _ticked,
                  seed: 'age',
                  onChanged:
                      _busy ? null : (v) => setState(() => _ticked = v),
                  label: 'I am 18 or older',
                ),
                const SizedBox(height: AppSpace.s),
                Text(
                    'By continuing, you agree to the Terms of Service and the '
                    'Privacy Policy.',
                    style: muted),
                Wrap(
                  spacing: AppSpace.s,
                  children: [
                    TextButton(
                      onPressed: () => openLink(context, ref, kTermsUrl,
                          fallback: kTermsUrl.toString()),
                      child: const PencilUnderline(
                          seed: 'terms', child: Text('Terms of Service')),
                    ),
                    TextButton(
                      onPressed: () => openLink(context, ref, kPrivacyPolicyUrl,
                          fallback: kPrivacyPolicyUrl.toString()),
                      child: const PencilUnderline(
                          seed: 'privacy', child: Text('Privacy Policy')),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.m),
                FilledButton(
                  onPressed: _ticked && !_busy ? _continue : null,
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48)),
                  child: const Text('Continue'),
                ),
                const SizedBox(height: AppSpace.l),
                Text('Persons under 18 must not use Snoutbook.',
                    textAlign: TextAlign.center, style: muted),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => ref.read(authControllerProvider.notifier).signOut(),
                  child: const Text('Sign out'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
