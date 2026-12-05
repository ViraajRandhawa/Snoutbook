import 'package:flutter/material.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/toggle_row.dart';
import '../../../data/map/map_pin.dart';
import '../../../core/widgets/spring_sheet.dart';

/// How a dog's kind reads on screen.
String kindLabel(DogKind kind) =>
    kind == DogKind.street ? 'Street dog' : 'Pet';

/// "Show on the map": the one map switch, on Add dog and on the dog's page.
/// A plain row with no line under it (round 8, R7): what the pin shows is
/// told once, in Settings, and before a pet goes on the map
/// ([confirmPetOnMap]).
class MapShowToggle extends StatelessWidget {
  const MapShowToggle({
    super.key,
    required this.kind,
    required this.value,
    required this.onChanged,
    this.busy = false,
    this.switchKey,
  });

  final DogKind kind;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool busy;
  final Key? switchKey;

  @override
  Widget build(BuildContext context) => ToggleRow(
        label: 'Show on the map',
        value: value,
        onChanged: onChanged,
        onText: 'Shown on the map',
        offText: 'Hidden from the map',
        busy: busy,
        switchKey: switchKey,
      );
}

/// The warning before a pet goes on the map (ADR-0023 § 5). True only if the
/// owner chose to show it.
Future<bool> confirmPetOnMap(BuildContext context) async {
  final yes = await showSpringSheet<bool>(
    context: context,
    builder: (sheetContext, _) {
      final theme = Theme.of(sheetContext);
      final t = sheetContext.snout;
      final body = theme.textTheme.bodyMedium?.copyWith(height: 1.45);
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(PhosphorIcons.warning(), color: t.redPencil, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('Put your pet on the map?',
                        style: theme.textTheme.titleMedium),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.m),
              Text(
                'The pin marks the spot you choose, with a 100 m circle '
                'around it, for anyone signed in to Snoutbook to see. If you '
                'pin your home, people can find it. You can pin a park or '
                'street you walk your pet in instead.',
                style: body,
              ),
              const SizedBox(height: AppSpace.s),
              Text(
                'It stays until you turn it off. Turning it off removes it '
                'straight away.',
                style: body,
              ),
              const SizedBox(height: AppSpace.l),
              FilledButton(
                onPressed: () => Navigator.pop(sheetContext, true),
                style:
                    FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: const Text('Show the area'),
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.pop(sheetContext, false),
                child: const Text('Keep it off'),
              ),
            ],
          ),
        ),
      );
    },
  );
  return yes ?? false;
}
