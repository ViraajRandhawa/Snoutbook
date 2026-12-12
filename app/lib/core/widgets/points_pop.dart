import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../motion/haptics.dart';
import '../motion/springs.dart';
import '../theme/snout_tokens.dart';
import 'notebook/pencil.dart';

/// The points pop (round 8 spec §3.2, §3.6, R14): a mint "+5" sticker that
/// springs in with a twist and a light tap. With [points] null it shows [label]
/// on plain paper instead (e.g. "Already counted": nothing was gained).
class PointsPop extends StatefulWidget {
  const PointsPop({
    super.key,
    this.points,
    this.label,
    this.delay = Duration.zero,
    this.haptic = true,
    this.size = 22,
  }) : assert(points != null || label != null);

  final int? points;
  final String? label;
  final Duration delay;
  final bool haptic;
  final double size;

  @override
  State<PointsPop> createState() => _PointsPopState();
}

class _PointsPopState extends State<PointsPop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
  );
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.delay, _play);
  }

  void _play() {
    if (!mounted) return;
    if (AppMotion.reduced(context)) {
      unawaited(_c.animateTo(1, duration: AppMotion.reducedFade));
    } else {
      unawaited(_c.animateWith(
        SpringSimulation(AppSprings.bouncy.description, 0, 1, 0),
      ));
    }
    if (widget.haptic && widget.points != null) Haptics.light();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final gained = widget.points != null;
    final text = gained ? '+${widget.points}' : widget.label!;
    final reduced = AppMotion.reduced(context);
    final label = Text(
      gained ? text : text.toUpperCase(),
      style: TextStyle(
        fontFamily: Theme.of(context).textTheme.labelSmall!.fontFamily,
        fontSize: gained ? widget.size : 13,
        fontWeight: FontWeight.w600,
        letterSpacing: gained ? 0 : 0.8,
        color: gained ? t.onHighlighter : t.inkMuted,
      ),
    );
    // R9-10: the points sit in a pencil loop with a drawn burst off the
    // corner; "already counted" is a tick and the words, no box.
    final Widget chip = gained
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              CustomPaint(
                foregroundPainter: PencilPainter(
                  seed: 'pop',
                  color: t.ink,
                  shape: PencilShape.rect,
                  radius: 8,
                  width: 1.4,
                  amp: 0.7,
                ),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: t.mint,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: label,
                ),
              ),
              Positioned(
                right: -22,
                top: -16,
                child: PencilGlyphIcon(
                  PencilGlyph.burst,
                  size: 26,
                  seed: 'pop',
                  color: t.ink,
                  width: 1.8,
                ),
              ),
            ],
          )
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PencilGlyphIcon(
                  PencilGlyph.check,
                  size: 16,
                  seed: 'counted',
                  color: t.mintInk,
                  width: 2.2,
                ),
                const SizedBox(width: 6),
                label,
              ],
            ),
          );
    return Semantics(
      liveRegion: true,
      label: gained ? '${widget.points} points' : text,
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _c,
        child: chip,
        builder: (context, child) {
          final v = _c.value;
          if (reduced) return Opacity(opacity: v.clamp(0.0, 1.0), child: child);
          return Opacity(
            opacity: v.clamp(0.0, 1.0),
            child: Transform.rotate(
              angle: (-20 + 16 * v) * math.pi / 180,
              child: Transform.scale(scale: math.max(v, 0), child: child),
            ),
          );
        },
      ),
    );
  }
}
