import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/location/geohash.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart' show HomePlace;
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';
import 'location_picker.dart';
import 'map_share.dart';

/// The registrant's map controls on a dog's profile (ADR-0023 § 5–6,
/// ADR-0028).
///
/// The switch shows whether a pin exists; there is no stored flag. On asks
/// where the dog lives with the location picker (area and city, or a pin by
/// hand) and puts the pin there; a pet only after the warning sheet. It never
/// uses the phone's position unless the person taps "I'm with the dog now"
/// in the picker. Off deletes the pin at once. "Move the pin" asks again.
class DogMapRow extends ConsumerStatefulWidget {
  const DogMapRow({super.key, required this.dog});

  final Dog dog;

  @override
  ConsumerState<DogMapRow> createState() => _DogMapRowState();
}

class _DogMapRowState extends ConsumerState<DogMapRow> {
  bool _busy = false;

  Dog get _dog => widget.dog;

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      _say('Sorry, that didn’t go through. Check your connection and try '
          'again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _place({String? pinCell}) async {
    final picked = await pickMapHome(context, _dog, pinCell: pinCell);
    final cell = picked?.cell;
    if (picked == null || cell == null || !mounted) return;
    await _run(() => ref.read(mapPinRepositoryProvider).place(
          _dog,
          HomePlace(
            cell: cell,
            // The place shown before, saved unchanged: the person checked it.
            source: picked.source ?? _dog.homeSource ?? HomeSource.checked,
          ),
          areaLabel: picked.areaLabel,
          city: picked.city,
        ));
  }

  Future<void> _toggle(bool on) async {
    if (!on) {
      await _run(() => ref.read(mapPinRepositoryProvider).remove(_dog.id));
      return;
    }
    if (_dog.kind == DogKind.pet && !await confirmPetOnMap(context)) return;
    await _place();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final kind = _dog.kind;
    final muted =
        theme.textTheme.bodySmall?.copyWith(color: t.inkMuted, height: 1.4);

    final header = Text('ON THE MAP',
        style: theme.textTheme.labelSmall?.copyWith(color: t.inkMuted));

    if (kind == null) {
      // Dogs registered before the map have no kind and so no pin (§ 4).
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const SizedBox(height: 6),
          Text(
            'Say whether ${_dog.name} is a street dog or a pet in Edit '
            'details, and you can put them on the map.',
            style: muted,
          ),
        ],
      );
    }

    final pinAsync = ref.watch(dogPinProvider(_dog.id));
    final pin = pinAsync.value;
    final shown = pin != null && pin.isShownAt(DateTime.now());
    final loading = pinAsync.isLoading && !pinAsync.hasValue;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show on the map'),
          subtitle: Text(mapShareHint(kind)),
          isThreeLine: true,
          value: shown,
          onChanged: _busy || loading ? null : _toggle,
        ),
        if (shown)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('map-move-pin'),
              onPressed: _busy ? null : () => _place(pinCell: pin.cell),
              icon: Icon(PhosphorIcons.mapPin()),
              label: const Text('Move the pin'),
            ),
          ),
      ],
    );
  }
}

/// Asks where [dog] lives, for its map pin: the location picker in a sheet,
/// started at the pin ([pinCell]) or at the dog's saved area. Null if the
/// person backs out.
Future<PickedLocation?> pickMapHome(BuildContext context, Dog dog,
    {String? pinCell}) {
  final kind = dog.kind!;
  String? start;
  if (pinCell != null && pinCell.length == kind.pinPrecision) {
    start = pinCell;
  } else if (dog.homeSource != null && dog.approxGeohash != null) {
    // A place the person named (not an older phone fix): start the pin at
    // the middle of its area, for them to move.
    final c = decodeGeohash(dog.approxGeohash!);
    start = encodeGeohash(c.centreLatitude, c.centreLongitude,
        precision: kind.pinPrecision);
  }
  return showModalBottomSheet<PickedLocation>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => _MapHomeSheet(dog: dog, startCell: start),
  );
}

class _MapHomeSheet extends StatefulWidget {
  const _MapHomeSheet({required this.dog, this.startCell});

  final Dog dog;
  final String? startCell;

  @override
  State<_MapHomeSheet> createState() => _MapHomeSheetState();
}

class _MapHomeSheetState extends State<_MapHomeSheet> {
  PickedLocation? _picked;

  @override
  void initState() {
    super.initState();
    // The picker only reports changes, and a start pin is already a place
    // the person can keep as it is.
    final start = widget.startCell;
    if (start != null) {
      _picked = PickedLocation(
        areaLabel: widget.dog.areaLabel ?? '',
        city: widget.dog.city ?? '',
        status: PickStatus.placed,
        cell: start,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final picked = _picked;
    return Padding(
      padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Where does ${widget.dog.name} live?',
                style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'The pin goes where you say, not where your phone is.',
              style: theme.textTheme.bodySmall?.copyWith(color: t.inkMuted),
            ),
            const SizedBox(height: 12),
            LocationPicker(
              kind: widget.dog.kind!,
              dogName: widget.dog.name,
              initialAreaLabel: widget.dog.areaLabel ?? '',
              initialCity: widget.dog.city ?? '',
              initialCell: widget.startCell,
              onChanged: (p) => setState(() => _picked = p),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('map-home-save'),
              onPressed: picked != null && picked.ready
                  ? () => Navigator.of(context).pop(picked)
                  : null,
              child: const Text('Put on the map'),
            ),
          ],
        ),
      ),
    );
  }
}
