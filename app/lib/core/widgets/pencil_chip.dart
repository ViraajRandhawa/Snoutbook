import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/snout_tokens.dart';
import 'notebook/pencil.dart';

/// A choice chip in pencil (R9-10, handdrawn.html "Pills, chips and tags"):
/// unselected, a muted loop round the label; selected, an ink band with LIGHT
/// text and a drawn tick (Vortex: readable on the ink; it doesn't rely on
/// colour alone). 40 pt tall with 2 pt slop above and below: a 44 pt target.
///
/// The themed FilterChip already looks like this; use PencilChip where the
/// wobble must stay put for one chip (the [seed] defaults to the label).
class PencilChip extends StatelessWidget {
  const PencilChip(
    this.label, {
    required this.selected,
    required this.onSelected,
    this.seed,
    super.key,
  });

  final String label;
  final bool selected;

  /// Null disables the chip.
  final ValueChanged<bool>? onSelected;
  final Object? seed;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final enabled = onSelected != null;
    final s = seed ?? 'chip-$label';
    final style = Theme.of(context).textTheme.labelLarge?.copyWith(
          color: selected ? t.onInk : (enabled ? t.ink : t.inkMuted),
        );
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: enabled
                ? () {
                    HapticFeedback.selectionClick();
                    onSelected!(!selected);
                  }
                : null,
            child: CustomPaint(
              painter: PencilChipPainter(
                seed: s,
                selected: selected,
                line: selected ? t.ink : (enabled ? t.inkMuted : t.rule),
                fill: t.ink,
              ),
              child: SizedBox(
                height: 40,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (selected) ...[
                        PencilGlyphIcon(
                          PencilGlyph.check,
                          size: 15,
                          seed: label,
                          color: t.onInk,
                          width: 1.5,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Text(label, style: style),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The chip's pencil: the band (selected only, 3 pt in from the top and
/// bottom, 4 pt from the ends), then the loop.
class PencilChipPainter extends CustomPainter {
  const PencilChipPainter({
    required this.seed,
    required this.selected,
    required this.line,
    required this.fill,
  });

  final Object seed;
  final bool selected;
  final Color line;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    if (selected) {
      Pencil.fillBand(
        canvas,
        Rect.fromLTRB(4, 3, size.width - 4, size.height - 3),
        seed: 'fill:$seed',
        color: fill,
      );
    }
    Pencil.strokeLoop(
      canvas,
      box.deflate(1),
      radius: 8,
      seed: seed,
      color: line,
      width: selected ? 1.5 : 1.2,
    );
  }

  @override
  bool shouldRepaint(PencilChipPainter old) =>
      old.seed != seed ||
      old.selected != selected ||
      old.line != line ||
      old.fill != fill;
}
