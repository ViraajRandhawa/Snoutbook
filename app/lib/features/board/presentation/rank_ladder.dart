import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../../core/motion/springs.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../core/widgets/notebook/tape.dart';
import '../../../data/board/pack_board.dart';

/// The ranks drawn across the page (R9-2, notes/r9-mockups/you.html): a pencil
/// line with a station for each rank, filled once you've reached it, the
/// highlighter run from the start to where your points put you, a taped YOU
/// tag there, the names and points under the stations, and what the next rank
/// needs. The highlighter draws itself in, at once under Reduce Motion.
class RankLadder extends StatelessWidget {
  const RankLadder({super.key, required this.points});

  final int points;

  /// Where the line meets the stations, from the top of the drawing.
  static const _lineY = 50.0;

  /// Where [points] stands, in stations: 0 is Pup, 1.5 halfway from Sniffer
  /// to Tracker, `levels.length - 1` the top rank.
  static double positionOf(int points) {
    var i = 0;
    while (i < levels.length - 1 && points >= levels[i + 1].from) {
      i++;
    }
    if (i == levels.length - 1) return i.toDouble();
    final from = levels[i].from, to = levels[i + 1].from;
    return i + ((points - from) / (to - from)).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final level = levelFor(points);
    final next = nextLevel(points);
    final current = levels.indexOf(level);
    final at = positionOf(points);
    final reduced = AppMotion.reduced(context);

    return Semantics(
      container: true,
      label: 'Ranks: ${[for (final l in levels) l.name].join(', ')}. '
          'You are a ${level.name}, '
          '${next == null ? 'the top rank' : '${next.from - points} points from ${next.name}'}.',
      excludeSemantics: true,
      child: Column(
        key: const Key('rank-ladder'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('RANKS', style: text.labelMedium?.copyWith(color: t.inkMuted)),
          LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth;
            final col = w / levels.length;
            final xs = [for (var k = 0; k < levels.length; k++) col / 2 + k * col];
            final youX = col / 2 + at * col;
            return SizedBox(
              height: _lineY + 12,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: reduced ? 1.0 : 0.0, end: 1.0),
                      duration: AppSprings.smooth.duration * 2,
                      curve: Curves.easeOutCubic,
                      builder: (context, progress, _) => CustomPaint(
                        painter: _LadderPainter(
                          xs: xs,
                          youX: youX,
                          reached: current,
                          progress: progress,
                          ink: t.ink,
                          paper: t.paper,
                          highlighter: t.highlighter,
                        ),
                      ),
                    ),
                  ),
                  // The tag sits above the line and grows upward with the text.
                  Positioned(
                    left: (youX - 32).clamp(0.0, w - 64),
                    width: 64,
                    bottom: 24,
                    child: const Center(
                      child: Tape(key: Key('ladder-you'), label: 'YOU'),
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var k = 0; k < levels.length; k++)
                Expanded(
                  child: Padding(
                    // Shrunk to fill their columns, they ran together.
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Column(
                    children: [
                      // One word a line ("Pack / leader"), shrunk, never
                      // broken mid-word, when the text is large.
                      for (final word in levels[k].name.split(' '))
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            word,
                            style: text.bodySmall?.copyWith(
                              fontSize: 14,
                              color: t.ink,
                              fontWeight: k == current
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${levels[k].from}',
                          style: text.labelSmall
                              ?.copyWith(color: t.inkMuted, fontSize: 11),
                        ),
                      ),
                    ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            next == null
                ? 'THE TOP RANK'
                : '${next.from - points} PTS TO ${next.name.toUpperCase()}',
            key: const Key('ladder-next'),
            textAlign: TextAlign.right,
            style: text.labelMedium?.copyWith(color: t.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _LadderPainter extends CustomPainter {
  const _LadderPainter({
    required this.xs,
    required this.youX,
    required this.reached,
    required this.progress,
    required this.ink,
    required this.paper,
    required this.highlighter,
  });

  final List<double> xs;
  final double youX;

  /// The last station reached.
  final int reached;
  final double progress;
  final Color ink;
  final Color paper;
  final Color highlighter;

  static const _y = RankLadder._lineY;

  @override
  void paint(Canvas canvas, Size size) {
    final x0 = xs.first;
    final pencil = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..color = ink;

    // The highlighter from the start to you, drawn whole then cut, so its
    // wobble doesn't change as it grows.
    if (youX > x0 && progress > 0) {
      final run = Pencil.line(Offset(x0, _y), Offset(youX, _y), seed: 3);
      for (final m in run.computeMetrics()) {
        canvas.drawPath(
          m.extractPath(0, m.length * progress),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 10
            ..color = highlighter.withValues(alpha: highlighter.a * 0.85),
        );
      }
    }

    canvas.drawPath(
      Pencil.line(Offset(x0, _y), Offset(xs.last, _y), seed: 7),
      pencil..strokeWidth = 1.6,
    );

    for (var k = 0; k < xs.length; k++) {
      final c = Offset(xs[k], _y);
      canvas.drawCircle(c, 8, Paint()..color = k <= reached ? ink : paper);
      canvas.drawPath(
        Pencil.outline(
          Pencil.shapePath(PencilShape.circle, Rect.fromCircle(center: c, radius: 8.5)),
          seed: k + 11,
          wobble: 0.05,
        ),
        pencil..strokeWidth = 1.6,
      );
    }

    // The YOU tag's string down to the line.
    canvas.drawLine(
      Offset(youX, _y - 11),
      Offset(youX, _y - 3),
      pencil..strokeWidth = 1.4,
    );
  }

  @override
  bool shouldRepaint(_LadderPainter old) =>
      !listEquals(old.xs, xs) ||
      old.youX != youX ||
      old.reached != reached ||
      old.progress != progress ||
      old.ink != ink ||
      old.paper != paper ||
      old.highlighter != highlighter;
}
