import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/snout_tokens.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/skeleton.dart';
// DeletionStep and its `label` copy live with the repository that defines the
// sequence, so the step names and their user-facing wording stay together.
import '../../../data/account/account_deletion_repository.dart';
import '../application/account_deletion_controller.dart';
import '../../../core/widgets/busy.dart';
import '../../../core/widgets/field_name.dart';

/// DELETE ACCOUNT (F014-T2). The explanation comes *before* the confirmation,
/// and it says plainly what survives: dogs keep their identities. That is
/// deliberate
/// ([Security § data deletion](../../../../docs/02-architecture/security.md#data-deletion)),
/// and a person deserves to know before they commit, not after.
class DeleteAccountScreen extends ConsumerStatefulWidget {
  const DeleteAccountScreen({super.key});

  @override
  ConsumerState<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends ConsumerState<DeleteAccountScreen> {
  final _confirm = TextEditingController();
  final _password = TextEditingController();

  /// Typing the word is the guard. A dialog with a red button is dismissed by
  /// reflex; typing DELETE cannot be.
  static const _phrase = 'DELETE';

  @override
  void initState() {
    super.initState();
    _confirm.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _confirm.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(accountDeletionControllerProvider);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Delete account')),
      body: switch (state) {
        DeletionRunning(:final step) => _Busy(message: step.label),
        DeletionDone() => const _Busy(message: 'Done. Signing you out…'),
        DeletionNeedsReauth() => _Reauth(
            password: _password,
            onConfirm: () => ref
                .read(accountDeletionControllerProvider.notifier)
                .reauthenticate(password: _password.text),
          ),
        _ => ListView(
            padding: const EdgeInsets.all(AppSpace.l),
            children: [
              Text('You can’t undo this.', style: text.titleMedium),
              const SizedBox(height: AppSpace.m),
              Text('What gets deleted', style: text.labelLarge),
              const SizedBox(height: AppSpace.xs),
              const _Bullets([
                'Your sign-in. You won’t be able to sign in to this account '
                    'again.',
                'Your display name, block list and 18+ confirmation.',
                'Your map pins.',
                'Your comments. The dog’s page shows “Comment deleted.”',
                'Your pack board score, and the list of dogs you met and '
                    'added.',
                'Your answers about scans, and the pictures kept with them.',
                'If you used Sign in with Apple, we also ask Apple to cut the '
                    'link. If that fails, remove Snoutbook in your Apple '
                    'Account settings.',
              ]),
              const SizedBox(height: AppSpace.m),
              Text('What stays', style: text.labelLarge),
              const SizedBox(height: AppSpace.xs),
              const _Bullets([
                'The dogs you registered stay with their photos, so people '
                    'can still find them. Your name comes off and they’ll show '
                    '“Registered by a neighbor”.',
                'After that, nobody can edit them. If you don’t want a dog to '
                    'stay, archive or delete it first.',
                'Records of your last scans. Each is kept for 24 hours after '
                    'its scan and deleted within about a day after that.',
                'An open report that involves you, until it’s settled.',
              ]),
              const SizedBox(height: AppSpace.l),
              Text('Type $_phrase to confirm', style: text.labelLarge),
              const SizedBox(height: AppSpace.xs),
              FieldName('Type $_phrase to confirm', child: TextField(
                controller: _confirm,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(hintText: _phrase),
              )),
              if (state case DeletionFailed(:final message)) ...[
                const SizedBox(height: AppSpace.m),
                Announced(Text(message, style: text.bodyMedium?.copyWith(color: scheme.error))),
              ],
              const SizedBox(height: AppSpace.l),
              AsyncButton.filled(
                onPressed: _confirm.text.trim().toUpperCase() == _phrase
                    ? () => ref
                        .read(accountDeletionControllerProvider.notifier)
                        .deleteAccount()
                    : null,
                style: FilledButton.styleFrom(
                  backgroundColor: scheme.error,
                  foregroundColor: scheme.onError,
                ),
                child: const Text('Delete my account'),
              ),
              const SizedBox(height: AppSpace.s),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Keep my account'),
              ),
            ],
          ),
      },
    );
  }
}

class _Bullets extends StatelessWidget {
  const _Bullets(this.items);

  final List<String> items;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context)
        .textTheme
        .bodyMedium
        ?.copyWith(color: context.snout.inkMuted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('•  ', style: style),
                Expanded(child: Text(item, style: style)),
              ],
            ),
          ),
      ],
    );
  }
}

class _Busy extends StatelessWidget {
  const _Busy({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SkeletonBlock(width: 160, height: 18),
          const SizedBox(height: AppSpace.s),
          const SkeletonBlock(width: 220, height: 14),
          const SizedBox(height: AppSpace.m),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

/// Firebase refuses to delete an Auth record on a stale session. Everything
/// else is already deleted by the time this shows, so the copy must not imply
/// the user is starting over.
class _Reauth extends StatelessWidget {
  const _Reauth({required this.password, required this.onConfirm});

  final TextEditingController password;
  final Future<void> Function() onConfirm;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(AppSpace.l),
      children: [
        Text('One last check', style: text.titleMedium),
        const SizedBox(height: AppSpace.s),
        Text(
          'Your data is deleted. Confirm it’s you and we’ll close your account.',
          style: text.bodyMedium?.copyWith(color: context.snout.inkMuted),
        ),
        const SizedBox(height: AppSpace.m),
        TextField(
          controller: password,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Password',
            helperText: 'Leave blank if you signed in with Google or Apple.',
          ),
        ),
        const SizedBox(height: AppSpace.m),
        AsyncButton.filled(
            onPressed: onConfirm, child: const Text('Confirm and finish')),
      ],
    );
  }
}
