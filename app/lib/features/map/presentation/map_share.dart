import 'package:flutter/material.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/map/map_pin.dart';

/// How a dog's kind reads on screen.
String kindLabel(DogKind kind) =>
    kind == DogKind.street ? 'Street dog' : 'Pet';

/// The line under a "Show on the map" switch.
String mapShareHint(DogKind kind) => switch (kind) {
      DogKind.street =>
        'The pin goes on the street where you’re standing, to about 150 m. '
            'It fades after a week and goes after four, unless you mark the '
            'dog seen again.',
      DogKind.pet => 'Off unless you choose. A pet shows as the area around '
          'where you’re standing, about 1 km across.',
    };

/// The warning before a pet goes on the map (ADR-0023 § 5). True only if the
/// owner chose to show it.
Future<bool> confirmPetOnMap(BuildContext context) async {
  final yes = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) {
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
                'A pet’s location is usually its home. The map won’t show '
                'your address, but it will show the area around where you’re '
                'standing now, about 1 km across, to anyone signed in to '
                'Snoutbook.',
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
