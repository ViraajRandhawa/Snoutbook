import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/toggle_row.dart';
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

/// The choice as a switch: in Settings, on the pick screen, and in the
/// first-pick note. It holds for this account on this phone, from now on.
class TrainingChoiceSwitch extends ConsumerWidget {
  const TrainingChoiceSwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(trainingChoiceProvider) ?? false;
    return ToggleRow(
      switchKey: const Key('training-choice'),
      label: kTrainingChoiceLabel,
      value: on,
      onChanged: (on) => changeTrainingChoice(context, ref, on),
      onText: 'On: photos you pick a dog for may teach it',
      offText: 'Off: photos you pick a dog for are not used',
    );
  }
}
