import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/heading.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';
import '../../map/data/pin_cache.dart';
import '../../map/presentation/location_picker.dart';
import '../application/home_fixup.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../core/widgets/busy.dart';

/// "Check where X lives" (round 3): the owner's older dogs whose place the
/// fix-up couldn't find from their area text. Each row opens the location
/// picker; "It's right" keeps the place the dog has.
class CheckHomeList extends ConsumerWidget {
  const CheckHomeList({required this.dogs, super.key});

  /// The owner's active dogs; only those the fix-up listed are shown.
  final List<Dog> dogs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final check = HomeFixup.toCheck(dogs, ref.watch(homeFixupProvider));
    if (check.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final t = context.snout;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.m, bottom: AppSpace.s),
      child: ReadApart(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Heading(Text('CHECK WHERE THEY LIVE',
              style: theme.textTheme.labelSmall?.copyWith(color: t.inkMuted))),
          const SizedBox(height: 4),
          Text(
            'We couldn’t find these on the map from their area. A wrong '
            'place means the wrong people see them nearby.',
            style: theme.textTheme.bodyLarge?.copyWith(color: t.inkMuted),
          ),
          for (final dog in check)
            Container(
              key: ValueKey('check-home-${dog.id}'),
              decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: t.rule))),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(dog.name,
                        style: theme.textTheme.bodyLarge
                            ?.copyWith(fontWeight: FontWeight.w600)),
                  ),
                  TextButton(
                    onPressed: () => CheckHomeSheet.show(context, dog),
                    child: const Text('Set it'),
                  ),
                  if (dog.approxGeohash != null)
                    TextButton(
                      onPressed: () => ref
                          .read(homeFixupProvider.notifier)
                          .confirm(dog.id),
                      child: const Text('It’s right'),
                    ),
                ],
              ),
            ),
        ],
      )),
    );
  }
}

/// The picker on its own, for one older dog. Saves the place and the words.
class CheckHomeSheet extends ConsumerStatefulWidget {
  const CheckHomeSheet({required this.dog, super.key});

  final Dog dog;

  static Future<void> show(BuildContext context, Dog dog) =>
      showSpringSheet<void>(
        context: context,
        builder: (context, _) => CheckHomeSheet(dog: dog),
      );

  @override
  ConsumerState<CheckHomeSheet> createState() => _CheckHomeSheetState();
}

class _CheckHomeSheetState extends ConsumerState<CheckHomeSheet> {
  PickedLocation? _picked;
  bool _saving = false;

  Future<void> _save() async {
    final p = _picked!;
    final map = ref.read(pinCacheProvider);
    final dogId = widget.dog.id;
    setState(() => _saving = true);
    try {
      await ref.read(dogRepositoryProvider).fixHome(
            dogId,
            HomePlace(cell: p.cell!, source: p.source ?? HomeSource.pin),
            areaLabel: p.areaLabel.trim(),
            city: p.city.trim(),
          );
      map.changed(dogId);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Sorry, that didn’t save. Check your connection and try again.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dog = widget.dog;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Heading(Text('Where ${dog.name} lives',
                    style: Theme.of(context).textTheme.titleLarge)),
              ),
              AsyncButton.filled(
                busy: _saving,
                onPressed: !(_picked?.ready ?? false) ? null : _save,
                child: const Text('Save'),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.m),
          LocationPicker(
            kind: dog.kind ?? DogKind.street,
            dogName: dog.name,
            initialAreaLabel: dog.areaLabel ?? '',
            initialCity: dog.city ?? '',
            onMap: ref.watch(dogPinProvider(dog.id)).value != null,
            onChanged: (p) => setState(() => _picked = p),
          ),
        ],
      ),
    );
  }
}
