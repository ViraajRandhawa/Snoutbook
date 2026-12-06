import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../theme/snout_tokens.dart';

/// The day or night page: a `paper` fill with 1 px `grid` lines every 14 pt
/// (round 9, R9-1: on every screen, sheet and the tab menu, light and dark).
///
/// It sits in three shared places, so no screen has to ask for it:
/// * behind the navigator (main.dart), for whatever shows between routes;
/// * under every page route, through [NotebookPageTransitionsBuilder] in the
///   theme, so a pushed page slides in on its own paper instead of showing
///   the page beneath through its transparent scaffold;
/// * inside every sheet ([showSpringSheet], the name sheet), with [radius].
///
/// So a screen keeps its Scaffold and AppBar transparent (the theme does) and
/// paints no page colour of its own. Screens that must not show the grid
/// (the camera) paint their own background above it.
class NotebookPaper extends StatelessWidget {
  const NotebookPaper({required this.child, this.radius, super.key});

  final Widget child;

  /// Rounds the top corners: a sheet's 14 pt.
  final double? radius;

  /// The space between grid lines, in logical pixels.
  static const pitch = _GridPainter.pitch;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final paper = ColoredBox(
      key: const Key('notebook-paper'),
      color: t.paper,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _GridPainter(t.grid),
          child: child,
        ),
      ),
    );
    final r = radius;
    if (r == null) return paper;
    return ClipRRect(
      borderRadius: BorderRadius.vertical(top: Radius.circular(r)),
      child: paper,
    );
  }
}

/// The theme's page transition: the iOS push (edge swipe-back included), with
/// each page on its own [NotebookPaper]. Pages are full-screen, so each page's
/// grid lines up with the one behind it.
class NotebookPageTransitionsBuilder extends PageTransitionsBuilder {
  const NotebookPageTransitionsBuilder();

  static const _ios = CupertinoPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _ios.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      NotebookPaper(child: child),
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
