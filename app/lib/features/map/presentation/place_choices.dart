import 'package:flutter/material.dart';

import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../data/place_search.dart';

/// "1.4 km", "250 m", "1,510 km": how far a found place is from the map's
/// middle. The number and its unit stay on one line.
String placeDistance(double metres) {
  if (metres < 950) return '${((metres / 50).round() * 50).clamp(50, 950)}\u00A0m';
  final km = metres / 1000;
  if (km < 10) return '${km.toStringAsFixed(1)}\u00A0km';
  final whole = km.round().toString();
  return '${whole.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},')}\u00A0km';
}

/// What a search found, to choose from: the pin moves only on a tap here.
class PlaceChoices extends StatelessWidget {
  const PlaceChoices({
    required this.found,
    required this.text,
    required this.onChosen,
    super.key,
  });

  final FoundPlaces found;

  /// What was searched for.
  final String text;
  final ValueChanged<FoundPlace> onChosen;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final style = Theme.of(context).textTheme;
    final note = found.nothingNear
        ? 'Nothing called “$text” near here. Further away:'
        : 'Which one?';
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Material(
        color: t.raised,
        elevation: 3,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: PencilBorder(
          seed: 'place-choices',
          shape: PencilShape.rect,
          radius: 12,
          width: 1.4,
          // In points: a share of this tall a card ran through the words.
          amp: 1.2,
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.42),
            child: ListView(
              key: const Key('place-choices'),
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 6),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(note,
                        key: const Key('place-choices-note'),
                        style: style.bodyMedium?.copyWith(color: t.inkMuted)),
                  ),
                ),
                for (final (n, place) in found.places.indexed)
                  _row(context, n, place),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int n, FoundPlace place) {
    final t = context.snout;
    final style = Theme.of(context).textTheme;
    final far = switch (place.metres) {
      final m? => placeDistance(m),
      null => '',
    };
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          key: Key('place-choice-$n'),
          onTap: () => onChosen(place),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(place.name,
                      style: style.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w600, color: t.ink)),
                  if (place.address.isNotEmpty || far.isNotEmpty)
                    Text(
                      [place.address, far]
                          .where((w) => w.isNotEmpty)
                          .join(' · '),
                      style: style.bodyMedium?.copyWith(color: t.inkMuted),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
