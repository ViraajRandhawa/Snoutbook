import 'package:flutter/widgets.dart';

import '../../theme/snout_tokens.dart';
import 'pencil.dart';

/// A paw print doodled in pencil (R9-10, handdrawn.html "Empty states"): a
/// pad and four toes, each a two-pass pencil ring. Decoration only, so it
/// carries no semantics.
class PencilPaw extends StatelessWidget {
  const PencilPaw({this.size = 72, this.seed = 'paw', this.color, super.key});

  final double size;
  final Object seed;

  /// Defaults to the page's muted ink.
  final Color? color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
          size: Size.square(size),
          painter: PencilPawPainter(
            seed: seed,
            color: color ?? context.snout.inkMuted,
          ),
        ),
      );
}

class PencilPawPainter extends CustomPainter {
  const PencilPawPainter({required this.seed, required this.color});

  final Object seed;
  final Color color;

  /// (x, y, radius) on a 96 pt grid: the pad, then the toes left to right.
  static const _rings = [
    (48.0, 60.0, 20.0),
    (24.0, 34.0, 8.0),
    (40.0, 22.0, 8.0),
    (57.0, 22.0, 8.0),
    (73.0, 34.0, 8.0),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.shortestSide / 96;
    if (k <= 0) return;
    final s = Pencil.seedOf(seed);
    final main = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    final light = Paint()
      ..color = color.withValues(alpha: color.a * 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < _rings.length; i++) {
      final (x, y, r) = _rings[i];
      final box = Rect.fromCircle(center: Offset(x * k, y * k), radius: r * k);
      for (final pass in [0, 1]) {
        final path = Pencil.cached(
          ('paw', box, s, i, pass),
          () => Pencil.outline(
            Pencil.shapePath(PencilShape.circle, box),
            seed: pass == 0 ? '$s-$i' : '$s-$i-2',
            wobble: pass == 0 ? 0.05 : 0.075,
            inset: pass == 0 ? 0 : 1.2,
          ),
        );
        canvas.drawPath(path, pass == 0 ? main : light);
      }
    }
  }

  @override
  bool shouldRepaint(PencilPawPainter old) =>
      old.seed != seed || old.color != color;
}
