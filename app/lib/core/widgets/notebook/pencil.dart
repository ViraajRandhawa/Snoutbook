import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../theme/snout_tokens.dart';

/// The base shapes a pencil outline can follow.
enum PencilShape {
  /// The largest circle that fits the box, centred.
  circle,

  /// A pill: a rounded rect whose corner radius is half its height.
  stadium,

  /// A rounded rect with [PencilPainter.radius] corners.
  rect,
}

/// Hand-drawn pencil lines (round 9, Vortex: "I really like the hand drawn
/// leaderboard"). Every outline is seeded: the same seed draws the same wobble
/// every time, so a person's ring or a chip never shimmers between frames.
///
/// The look comes from notes/r9-mockups/you.html: a loose pass that starts at a
/// random point, wobbles about the true outline, overshoots its own start and
/// drifts outward at the end; then a lighter second pass just inside it.
///
/// Most callers want [PencilBorder] (a widget) or [PencilPainter] (for a
/// CustomPaint). [Pencil.outline] and [Pencil.line] give the raw paths.
abstract final class Pencil {
  /// A stable 32-bit seed: an int is used as is; anything else is hashed from
  /// its `toString()` with FNV-1a (not `hashCode`, which may differ between
  /// runs or platforms).
  static int seedOf(Object seed) {
    if (seed is int) return seed & 0xFFFFFFFF;
    var h = 0x811C9DC5;
    for (final c in seed.toString().codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
    }
    return h;
  }

  /// The clean shape for [shape] inside [rect].
  static Path shapePath(PencilShape shape, Rect rect, {double radius = 4}) {
    switch (shape) {
      case PencilShape.circle:
        return Path()
          ..addOval(
            Rect.fromCircle(center: rect.center, radius: rect.shortestSide / 2),
          );
      case PencilShape.stadium:
        return Path()
          ..addRRect(
            RRect.fromRectAndRadius(rect, Radius.circular(rect.shortestSide / 2)),
          );
      case PencilShape.rect:
        return Path()
          ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    }
  }

  /// One pencil pass along the first contour of [shape].
  ///
  /// [wobble] is the drift off the true line, as a share of half the shape's
  /// shorter side (0.03 on a 40 pt ring is about 1 pt). [inset] moves the pass
  /// inward by that many points. A closed shape is drawn from a seeded start
  /// round past it again by [overshoot] (a share of the perimeter, plus up to
  /// 4 % more), with the tail drifting outward like a pencil lifting off.
  static Path outline(
    Path shape, {
    required Object seed,
    double wobble = 0.03,
    double inset = 0,
    double overshoot = 0.056,
  }) {
    final metrics = shape.computeMetrics().toList();
    if (metrics.isEmpty) return Path();
    final metric = metrics.first;
    final length = metric.length;
    if (length <= 0) return Path();

    final rand = _Rand(seedOf(seed));
    final bounds = shape.getBounds();
    final half = math.min(bounds.width, bounds.height) / 2;
    final closed = metric.isClosed;

    final start = closed ? rand.next() : 0.0;
    final sweep = closed ? 1 + overshoot + rand.next() * 0.04 : 1.0;
    final p1 = rand.next() * 2 * math.pi;
    final p2 = rand.next() * 2 * math.pi;
    final shift = Offset(
      (rand.next() - 0.5) * half * 0.04,
      (rand.next() - 0.5) * half * 0.04,
    );

    // Outward is to the left or right of the direction of travel, depending
    // on which way the contour winds.
    final orient = closed && _signedArea(metric) < 0 ? -1.0 : 1.0;

    final n = math.max(24, (length / 6).round());
    final points = <Offset>[];
    for (var i = 0; i <= n; i++) {
      final t = i / n;
      final along = start + sweep * t;
      final at = closed ? (along % 1) * length : along * length;
      final tangent = metric.getTangentForOffset(at.clamp(0.0, length));
      if (tangent == null) continue;
      final v = tangent.vector;
      final normal = Offset(v.dy, -v.dx) * orient;
      final phase = 2 * math.pi * along;
      final drift = half *
              (wobble * math.sin(2 * phase + p1) +
                  wobble * 0.6 * math.sin(3 * phase + p2)) +
          (closed && t > 0.9 ? (t - 0.9) * half * 0.25 : 0) -
          inset;
      points.add(tangent.position + normal * drift + shift);
    }
    return _smooth(points);
  }

  /// A pencil line from [a] to [b] that shakes by up to [jitter] points
  /// either side, the same way every time for one [seed].
  static Path line(
    Offset a,
    Offset b, {
    required Object seed,
    double jitter = 0.8,
  }) {
    final rand = _Rand(seedOf(seed));
    final d = b - a;
    final len = d.distance;
    if (len == 0) return Path();
    final normal = Offset(-d.dy / len, d.dx / len);
    final n = math.max(8, (len / 14).round());
    final points = <Offset>[a];
    for (var i = 1; i < n; i++) {
      points.add(a + d * (i / n) + normal * ((rand.next() - 0.5) * 2 * jitter));
    }
    points.add(b);
    return _smooth(points);
  }

  /// Quadratic curves through the midpoints: soft like a pencil, no corners.
  static Path _smooth(List<Offset> pts) {
    final path = Path();
    if (pts.isEmpty) return path;
    path.moveTo(pts.first.dx, pts.first.dy);
    if (pts.length == 2) {
      path.lineTo(pts.last.dx, pts.last.dy);
      return path;
    }
    for (var i = 1; i < pts.length - 1; i++) {
      final m = Offset.lerp(pts[i], pts[i + 1], 0.5)!;
      path.quadraticBezierTo(pts[i].dx, pts[i].dy, m.dx, m.dy);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    return path;
  }

  /// Positive when the contour runs clockwise on screen (y grows down).
  static double _signedArea(ui.PathMetric metric) {
    const k = 16;
    final pts = [
      for (var i = 0; i < k; i++)
        metric.getTangentForOffset(metric.length * i / k)?.position ??
            Offset.zero,
    ];
    var sum = 0.0;
    for (var i = 0; i < k; i++) {
      final p = pts[i];
      final q = pts[(i + 1) % k];
      sum += p.dx * q.dy - q.dx * p.dy;
    }
    return sum / 2;
  }
}

/// xorshift32: small, fast and the same on every platform.
class _Rand {
  _Rand(int seed) : _s = (seed & 0xFFFFFFFF) == 0 ? 0x9E3779B9 : seed & 0xFFFFFFFF;

  int _s;

  double next() {
    var s = _s;
    s ^= (s << 13) & 0xFFFFFFFF;
    s ^= s >> 17;
    s ^= (s << 5) & 0xFFFFFFFF;
    _s = s;
    return s / 4294967296.0;
  }
}

typedef _OutlineKey = (
  PencilShape shape,
  Rect rect,
  double radius,
  int seed,
  double wobble,
  double inset,
);

/// The last outlines drawn, so a list scrolling past many rings builds each
/// path once rather than on every paint.
final _cache = LinkedHashMap<_OutlineKey, Path>();
const _cacheSize = 256;

Path _cachedOutline(_OutlineKey key) {
  final hit = _cache.remove(key);
  if (hit != null) {
    _cache[key] = hit; // most recent last
    return hit;
  }
  final path = Pencil.outline(
    Pencil.shapePath(key.$1, key.$2, radius: key.$3),
    seed: key.$4,
    wobble: key.$5,
    inset: key.$6,
  );
  _cache[key] = path;
  if (_cache.length > _cacheSize) _cache.remove(_cache.keys.first);
  return path;
}

/// Paints a seeded pencil outline of [shape] inside its box: a [width] pass in
/// [color], then a lighter half-width pass 1.5 pt inside it (when [passes] is
/// 2). [fill] paints the clean shape underneath, [fillInset] points in from
/// the stroke (a dot inside a ring wants a large one).
///
/// [progress] below 1 draws only that share of each pass: the pencil drawing
/// itself in. Animate it only when MediaQuery.disableAnimationsOf is false.
///
/// The outline sits inside the box, [width] × 1.5 in from each edge, so a
/// stroke never clips. Paths are cached by shape, size and seed.
class PencilPainter extends CustomPainter {
  const PencilPainter({
    required this.seed,
    required this.color,
    this.shape = PencilShape.circle,
    this.width = 1.6,
    this.passes = 2,
    this.radius = 4,
    this.wobble = 0.03,
    this.fill,
    this.fillInset,
    this.progress = 1,
  });

  /// Anything stable: a person's uid or name, a chip's label, an int.
  final Object seed;
  final Color color;
  final PencilShape shape;
  final double width;

  /// 1 for a single line (small badges), 2 for the full pencil look.
  final int passes;

  /// Corner radius for [PencilShape.rect].
  final double radius;
  final double wobble;
  final Color? fill;

  /// How far inside the stroke the fill stops; default width × 0.3.
  final double? fillInset;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final pad = width * 1.5;
    final rect = (Offset.zero & size).deflate(pad);
    if (rect.isEmpty) return;
    final s = Pencil.seedOf(seed);

    final f = fill;
    if (f != null) {
      final inner = rect.deflate(fillInset ?? width * 0.3);
      if (!inner.isEmpty) {
        canvas.drawPath(
          Pencil.shapePath(shape, inner, radius: radius),
          Paint()..color = f,
        );
      }
    }
    if (progress <= 0) return;

    final first = _cachedOutline(
      (shape, rect, radius, s, wobble, 0.0),
    );
    _stroke(canvas, first, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round);

    if (passes > 1) {
      final second = _cachedOutline(
        (shape, rect, radius, s ^ 0x9E3779B9, wobble * 1.5, 1.5),
      );
      _stroke(canvas, second, Paint()
        ..color = color.withValues(alpha: color.a * 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width * 0.5
        ..strokeCap = StrokeCap.round);
    }
  }

  void _stroke(Canvas canvas, Path path, Paint paint) {
    if (progress >= 1) {
      canvas.drawPath(path, paint);
      return;
    }
    for (final m in path.computeMetrics()) {
      canvas.drawPath(m.extractPath(0, m.length * progress), paint);
    }
  }

  @override
  bool shouldRepaint(PencilPainter old) =>
      old.seed != seed ||
      old.color != color ||
      old.shape != shape ||
      old.width != width ||
      old.passes != passes ||
      old.radius != radius ||
      old.wobble != wobble ||
      old.fill != fill ||
      old.fillInset != fillInset ||
      old.progress != progress;
}

/// A pencil outline around [child]: a chip, a card, a ring around an avatar.
/// [color] defaults to the page's ink. Add [padding] to keep the child clear
/// of the line (the stroke sits [width] × 1.5 in from the box edge).
class PencilBorder extends StatelessWidget {
  const PencilBorder({
    required this.seed,
    this.shape = PencilShape.stadium,
    this.color,
    this.width = 1.6,
    this.passes = 2,
    this.radius = 4,
    this.wobble = 0.03,
    this.fill,
    this.fillInset,
    this.padding = EdgeInsets.zero,
    this.child,
    super.key,
  });

  final Object seed;
  final PencilShape shape;
  final Color? color;
  final double width;
  final int passes;
  final double radius;
  final double wobble;
  final Color? fill;
  final double? fillInset;
  final EdgeInsetsGeometry padding;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: PencilPainter(
        seed: seed,
        color: color ?? context.snout.ink,
        shape: shape,
        width: width,
        passes: passes,
        radius: radius,
        wobble: wobble,
        fill: fill,
        fillInset: fillInset,
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}
