import 'package:flutter/material.dart';

import '../motion/haptics.dart';
import '../theme/snout_tokens.dart';
import 'notebook/pencil.dart';

/// A tick box on the page (R9-10, handdrawn.html "Age gate"): a pencil square
/// with a drawn tick when [value] is true, then [label]. The whole row is the
/// tap target, at least 44 pt tall. Null [onChanged] disables it.
class PencilCheckRow extends StatelessWidget {
  const PencilCheckRow({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
    this.seed = 'check',
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;
  final Object seed;

  static const box = 24.0;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final enabled = onChanged != null;
    final line = enabled ? t.ink : t.rule;
    return Semantics(
      checked: value,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: enabled ? () => onChanged!(!value) : null,
      child: InkWell(
        onTap: enabled
            ? () {
                Haptics.selection();
                onChanged!(!value);
              }
            : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            children: [
              SizedBox.square(
                dimension: box,
                child: CustomPaint(
                  painter: PencilPainter(
                    seed: 'box-$seed',
                    color: line,
                    shape: PencilShape.rect,
                    radius: 3,
                    width: 1.5,
                    amp: 0.6,
                  ),
                  child: value
                      ? Center(
                          child: PencilGlyphIcon(
                            PencilGlyph.check,
                            size: 18,
                            seed: 'tick-$seed',
                            color: line,
                            width: 2.2,
                          ),
                        )
                      : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: enabled ? t.ink : t.inkMuted,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [child] (a link's text) with one pencil pass under it in place of a
/// typed underline.
class PencilUnderline extends StatelessWidget {
  const PencilUnderline({required this.seed, required this.child, super.key});

  final Object seed;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: PencilRulePainter(
          seed: 'link-$seed',
          color: context.snout.ink,
          width: 1.2,
          amp: 0.6,
          passes: 1,
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: child,
        ),
      );
}
