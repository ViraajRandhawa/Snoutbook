import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/training_choice.dart';

/// What the choice is called everywhere, the Privacy Policy included.
const kTrainingChoiceLabel = 'Let my picks teach Snoutbook';

/// Changes the choice, and says so when the phone could not store it.
Future<void> changeTrainingChoice(
    BuildContext context, WidgetRef ref, bool on) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (await ref.read(trainingChoiceProvider.notifier).set(on)) return;
  messenger?.showSnackBar(SnackBar(
    content: Text(on
        ? 'Couldn’t save that. It stays off.'
        : 'Couldn’t save that. It’s off until you close Snoutbook.'),
  ));
}

/// The choice as a switch, in Settings and in the first-pick note.
class TrainingChoiceSwitch extends ConsumerWidget {
  const TrainingChoiceSwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(trainingChoiceProvider) ?? false;
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text(kTrainingChoiceLabel),
      subtitle: Text(on
          ? 'On for this account on this phone: photos you pick a dog for '
              'from now on may be used'
          : 'Off for this account on this phone: photos you pick a dog for '
              'from now on are not used'),
      value: on,
      onChanged: (on) => changeTrainingChoice(context, ref, on),
    );
  }
}
