import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
// DeletionStep and its `label` copy live with the repository that defines the
// sequence, so the step names and their user-facing wording stay together.
import '../../../data/account/account_deletion_repository.dart';
import '../application/account_deletion_controller.dart';

/// DELETE ACCOUNT (F014-T2). The explanation comes *before* the confirmation,
/// and it says plainly what survives — dogs keep their identities, message text
/// stays with the name stripped off. Both are deliberate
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
              Text('This cannot be undone.', style: text.titleMedium),
              const SizedBox(height: AppSpace.m),
              Text('What gets deleted', style: text.labelLarge),
              const SizedBox(height: AppSpace.xs),
              const _Bullets([
                'Your account — you will not be able to sign in again.',
                'Your scan history and the photos you took while scanning.',
                'Your profile and your block list.',
              ]),
              const SizedBox(height: AppSpace.m),
              Text('What stays, and why', style: text.labelLarge),
              const SizedBox(height: AppSpace.xs),
              const _Bullets([
                'Dogs you registered stay in Snoutbook. A dog is a community '
                    'identity, not your content — if a dog disappeared when '
                    'the person who named it left, the neighbourhood would '
                    'lose the dog. Your name comes off; they will read '
                    '"Registered by a neighbor".',
                'Because nobody is attached to those dogs any more, they can '
                    'no longer be edited by anyone.',
                'The text of your chat messages stays, with your name removed. '
                    'Deleting the words would tear holes in other people\'s '
                    'conversations. If you want specific messages gone, delete '
                    'them yourself first, then come back here.',
              ]),
              const SizedBox(height: AppSpace.l),
              Text('Type $_phrase to confirm', style: text.labelLarge),
              const SizedBox(height: AppSpace.xs),
              TextField(
                controller: _confirm,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(hintText: _phrase),
              ),
              if (state case DeletionFailed(:final message)) ...[
                const SizedBox(height: AppSpace.m),
                Text(message, style: text.bodyMedium?.copyWith(color: scheme.error)),
              ],
              const SizedBox(height: AppSpace.l),
              FilledButton(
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
        ?.copyWith(color: AppColors.mocha);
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
          const CircularProgressIndicator(),
          const SizedBox(height: AppSpace.m),
          Text(message, style: Theme.of(context).textTheme.bodyMedium),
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
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(AppSpace.l),
      children: [
        Text('One last check', style: text.titleMedium),
        const SizedBox(height: AppSpace.s),
        Text(
          'Your data has been deleted. To close the account itself, please '
          'confirm it is you — sign-ins go stale for security.',
          style: text.bodyMedium?.copyWith(color: AppColors.mocha),
        ),
        const SizedBox(height: AppSpace.m),
        TextField(
          controller: password,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Password',
            helperText: 'Leave blank if you signed in with Google.',
          ),
        ),
        const SizedBox(height: AppSpace.m),
        FilledButton(onPressed: onConfirm, child: const Text('Confirm and finish')),
      ],
    );
  }
}
