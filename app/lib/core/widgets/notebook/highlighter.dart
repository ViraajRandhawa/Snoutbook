import 'package:flutter/material.dart';

import '../../theme/snout_tokens.dart';

/// A highlighter band behind the lower ~45 % of its child (a text line). It
/// draws left to right in 180 ms when [active] turns on, and is instant when the
/// platform has animations off.
class HighlighterSwipe extends StatelessWidget {
  const HighlighterSwipe({
    required this.active,
    required this.child,
    super.key,
  });

  final bool active;
  final Widget child;

  static const duration = Duration(milliseconds: 180);

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: active ? 1 : 0),
      duration: reduce ? Duration.zero : duration,
      curve: Curves.easeOut,
      builder: (context, progress, child) => CustomPaint(
        painter: _BandPainter(progress: progress, color: t.highlighter),
        child: child,
      ),
      child: child,
    );
  }
}

/// A single fact marked for attention. Wraps [text] in the band; use one per
/// screen at most.
class HighlighterMark extends StatelessWidget {
  const HighlighterMark({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      HighlighterSwipe(active: true, child: child);
}

class _BandPainter extends CustomPainter {
  _BandPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final top = size.height * 0.55;
    final bottom = size.height * 0.92;
    final width = size.width * progress;
    canvas.drawRect(
      Rect.fromLTRB(0, top, width, bottom),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_BandPainter old) =>
      old.progress != progress || old.color != color;
}
