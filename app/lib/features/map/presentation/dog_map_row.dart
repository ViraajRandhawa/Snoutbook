import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';
import '../data/map_location.dart';
import 'map_share.dart';

/// The registrant's map controls on a dog's profile (ADR-0023 § 5–6).
///
/// The switch shows whether a pin exists; there is no stored flag. On places
/// the pin at the registrant's current cell (a pet only after the warning
/// sheet), off deletes it at once. A street dog's pin can be renewed with
/// "Seen here today".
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

  Future<void> _place() => _run(() async {
        final fix =
            await ref.read(mapLocationProvider).pinCell(_dog.kind!);
        final cell = fix.cell;
        if (cell == null) {
          _say(pinProblemText(fix.problem!));
          return;
        }
        await ref.read(mapPinRepositoryProvider).place(_dog, cell);
      });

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

    final now = DateTime.now();
    final pinAsync = ref.watch(dogPinProvider(_dog.id));
    final pin = pinAsync.value;
    final shown = pin != null && pin.isShownAt(now);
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
        if (kind == DogKind.street && pin != null && shown) ...[
          Text('Last seen here ${seenAgo(pin.seenAt, now)}.', style: muted),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : _place,
              icon: Icon(PhosphorIcons.mapPin()),
              label: const Text('Seen here today'),
            ),
          ),
        ],
      ],
    );
  }
}

/// "today", "yesterday", "5 days ago".
String seenAgo(DateTime seenAt, DateTime now) {
  final days = DateTime(now.year, now.month, now.day)
      .difference(DateTime(seenAt.year, seenAt.month, seenAt.day))
      .inDays;
  if (days <= 0) return 'today';
  if (days == 1) return 'yesterday';
  return '$days days ago';
}
