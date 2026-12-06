import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion/springs.dart';
import '../theme/snout_tokens.dart';
import 'notebook/pencil.dart';

/// The app's on/off switch in pencil (R9-10, handdrawn.html "Toggles"): a
/// 51 × 31 pt track in a 44 pt hit box. On: an ink loop round a mint track
/// with a pencil tick, so the state never rests on colour alone. Off: an
/// empty muted loop. The thumb, a pencil ring on paper, slides on the quick
/// spring with a selection haptic.
class PencilSwitch extends StatelessWidget {
  const PencilSwitch({
    required this.value,
    required this.onChanged,
    this.seed = 'switch',
    super.key,
  });

  final bool value;

  /// Null disables the switch.
  final ValueChanged<bool>? onChanged;
  final Object seed;

  static const trackSize = Size(51, 31);

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final enabled = onChanged != null;
    final reduce = MediaQuery.disableAnimationsOf(context);
    const spring = AppSprings.quick;
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                onChanged!(!value);
              }
            : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 51, minHeight: 44),
          child: Center(
            widthFactor: 1,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: value ? 1.0 : 0.0),
              duration: reduce ? Duration.zero : spring.duration,
              curve: spring.curve,
              builder: (context, at, _) => CustomPaint(
                size: trackSize,
                painter: PencilSwitchPainter(
                  at: at,
                  on: value,
                  seed: seed,
                  line: !enabled ? t.rule : (value ? t.ink : t.inkMuted),
                  track: t.mint,
                  // The mockup's tick: day ink in both themes, as the
                  // mint under it stays light.
                  tick: const Color(0xFF1E2944),
                  thumb: t.paper,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [at] runs 0 (off) to 1 (on), and may pass either end on the spring.
class PencilSwitchPainter extends CustomPainter {
  const PencilSwitchPainter({
    required this.at,
    required this.on,
    required this.seed,
    required this.line,
    required this.track,
    required this.tick,
    required this.thumb,
  });

  final double at;
  final bool on;
  final Object seed;
  final Color line;
  final Color track;
  final Color tick;
  final Color thumb;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final shown = at.clamp(0.0, 1.0);
    if (shown > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(box.deflate(1), Radius.circular(size.height / 2)),
        Paint()..color = track.withValues(alpha: track.a * shown),
      );
    }
    Pencil.strokeLoop(
      canvas,
      box,
      radius: size.height / 2,
      seed: 'sw-$seed',
      color: line,
      width: 1.5,
    );
    if (on) {
      final g = Rect.fromLTWH(5, (size.height - 19) / 2, 19, 19);
      final paint = Paint()
        ..color = tick.withValues(alpha: tick.a * shown)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 * 19 / 24
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(
        Pencil.cached(
          ('switch-tick', g, Pencil.seedOf(seed)),
          () => Pencil.glyph(PencilGlyph.check, g, seed: seed),
        ),
        paint,
      );
    }
    const d = 27.0;
    final x = 2 + (size.width - d - 4) * at;
    final ring = Rect.fromLTWH(x, (size.height - d) / 2, d, d);
    canvas.drawOval(ring.deflate(1), Paint()..color = thumb);
    // Built once at the origin, then only moved as the thumb slides.
    final outline = Pencil.cached(
      ('switch-thumb', Pencil.seedOf(seed)),
      () => Pencil.outline(
        Pencil.shapePath(
          PencilShape.circle,
          const Rect.fromLTWH(1, 1, d - 2, d - 2),
        ),
        seed: 'thumb-$seed',
      ),
    );
    canvas.drawPath(
      outline.shift(ring.topLeft),
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(PencilSwitchPainter old) =>
      old.at != at ||
      old.on != on ||
      old.seed != seed ||
      old.line != line ||
      old.track != track ||
      old.tick != tick ||
      old.thumb != thumb;
}
