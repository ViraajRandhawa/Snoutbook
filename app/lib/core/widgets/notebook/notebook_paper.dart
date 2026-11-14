import 'package:flutter/material.dart';

import '../../theme/snout_tokens.dart';

/// The day or night page: a `paper` fill with 1 px `grid` lines every 14 pt,
/// painted once behind the whole app (main.dart wraps the navigator in it).
/// Screens that must not show the grid (the camera) paint their own background
/// above it.
class NotebookPaper extends StatelessWidget {
  const NotebookPaper({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return ColoredBox(
      color: t.paper,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _GridPainter(t.grid),
          child: child,
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter(this.color);

  static const pitch = 14.0;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color
      ..strokeWidth = 1
      ..isAntiAlias = false;
    for (var x = 0.0; x <= size.width; x += pitch) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
    }
    for (var y = 0.0; y <= size.height; y += pitch) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
  }

  @override
  bool shouldRepaint(_GridPainter oldDelegate) => oldDelegate.color != color;
}
