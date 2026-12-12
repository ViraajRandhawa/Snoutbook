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

/// The hand-drawn glyphs of R9-10 (handdrawn.html `gl`): [Pencil.glyph] gives
/// the path, [PencilGlyphIcon] draws one where an Icon would go.
enum PencilGlyph { close, plus, check, chevron, back, caret, burst }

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

  /// The pencil loop of the R9-10 mockup (handdrawn.html `loopPath`) round a
  /// rounded rect: walked by arc length, the wobble [amp] in points (not a
  /// share of the size, so a tall card is as calm as a chip), starting a touch
  /// inside and drifting out past its own start at the end.
  static Path loop(
    Rect rect, {
    required double radius,
    required Object seed,
    double amp = 1,
  }) {
    final w = rect.width;
    final h = rect.height;
    if (w <= 0 || h <= 0) return Path();
    final r = math.max(0.0, math.min(radius, math.min(w, h) / 2));
    final perimeter = 2 * (w - 2 * r) + 2 * (h - 2 * r) + 2 * math.pi * r;
    if (perimeter <= 0) return Path();
    final rand = _Rand(seedOf(seed));
    final s0 = rand.next() * perimeter;
    final sweep = perimeter * (1.03 + rand.next() * 0.04);
    final k1 = math.max(2, (perimeter / 150).round());
    final k2 = k1 + 1;
    final p1 = rand.next() * 2 * math.pi;
    final p2 = rand.next() * 2 * math.pi;
    final n = math.min(170, math.max(36, (perimeter / 7).round()));
    final points = <Offset>[];
    for (var i = 0; i <= n; i++) {
      final t = i / n;
      final (at, normal) = _rrAt(w, h, r, s0 + sweep * t);
      final wave = amp *
          (math.sin(2 * math.pi * k1 * t + p1) +
              0.6 * math.sin(2 * math.pi * k2 * t + p2)) *
          0.6;
      final tail = t > 0.92 ? (t - 0.92) / 0.08 * amp * 2.2 : 0.0;
      final head = t < 0.05 ? (0.05 - t) / 0.05 * amp * 0.8 : 0.0;
      points.add(rect.topLeft + at + normal * (wave + tail - head));
    }
    return _smooth(points);
  }

  /// A point on a rounded rect's edge (top-left at 0,0) at arc length [s]
  /// from the top-left end of the top side, with its outward normal.
  static (Offset, Offset) _rrAt(double w, double h, double r, double s) {
    final a = w - 2 * r;
    final b = h - 2 * r;
    final q = math.pi * r / 2;
    var d = s % (2 * a + 2 * b + 4 * q);
    if (d < a) return (Offset(r + d, 0), const Offset(0, -1));
    d -= a;
    if (d < q) return _arc(w - r, r, r, -math.pi / 2 + d / r);
    d -= q;
    if (d < b) return (Offset(w, r + d), const Offset(1, 0));
    d -= b;
    if (d < q) return _arc(w - r, h - r, r, d / r);
    d -= q;
    if (d < a) return (Offset(w - r - d, h), const Offset(0, 1));
    d -= a;
    if (d < q) return _arc(r, h - r, r, math.pi / 2 + d / r);
    d -= q;
    if (d < b) return (Offset(0, h - r - d), const Offset(-1, 0));
    d -= b;
    if (r <= 0) return (Offset.zero, const Offset(-0.7071, -0.7071));
    return _arc(r, r, r, math.pi + d / r);
  }

  static (Offset, Offset) _arc(double cx, double cy, double r, double angle) {
    final normal = Offset(math.cos(angle), math.sin(angle));
    return (Offset(cx, cy) + normal * r, normal);
  }

  /// A ruled pencil line at height [y] (handdrawn.html `linePath`): a slight
  /// bow and a slow wave of about [amp] points, starting a hair after [x1] and
  /// running a few points past [x2].
  static Path rule(
    double x1,
    double x2,
    double y, {
    required Object seed,
    double amp = 1,
  }) {
    final length = x2 - x1;
    if (length <= 0) return Path();
    final rand = _Rand(seedOf(seed));
    final n = math.max(8, (length / 12).round());
    final bow = (rand.next() - 0.5) * amp * 2;
    final phase = rand.next() * 2 * math.pi;
    final k = 1 + rand.next() * 1.5;
    final late = rand.next() * 2;
    final over = 1 + rand.next() * 3;
    final points = <Offset>[
      for (var i = 0; i <= n; i++)
        Offset(
          x1 + late + (length - late + over) * i / n,
          y +
              bow * math.sin(math.pi * i / n) +
              amp * 0.45 * math.sin(2 * math.pi * k * i / n + phase),
        ),
    ];
    return _smooth(points);
  }

  /// A highlighter band filling [size] (handdrawn.html `bandPath`): slightly
  /// uneven long edges and torn short ends. Fill it; don't stroke it.
  static Path band(Size size, {required Object seed}) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return Path();
    final rand = _Rand(seedOf(seed));
    final n = math.max(4, (w / 18).round());
    final points = <Offset>[
      for (var i = 0; i <= n; i++)
        Offset(w * i / n, h * 0.04 + (rand.next() - 0.5) * h * 0.10),
      Offset(w + 1 + rand.next() * 3, h * 0.3),
      Offset(w - 1 + rand.next() * 2, h * 0.62),
      Offset(w + 1 + rand.next() * 3, h * 0.96),
      for (var i = n; i >= 0; i--)
        Offset(w * i / n, h * 0.96 + (rand.next() - 0.5) * h * 0.10),
      Offset(-1 - rand.next() * 3, h * 0.7),
      Offset(1 - rand.next() * 2, h * 0.38),
      Offset(-1 - rand.next() * 2, h * 0.06),
    ];
    return Path()..addPolygon(points, true);
  }

  /// A hand-drawn [glyph] on the 24-point grid of handdrawn.html `gl`, scaled
  /// into [box] (a square). Stroke it with round caps, about box.width / 12.
  static Path glyph(PencilGlyph glyph, Rect box, {required Object seed}) {
    final rand = _Rand(seedOf('${glyph.name}:$seed'));
    final s = box.width / 24;
    double j(double a) => (rand.next() - 0.5) * a;
    Offset p(double x, double y, [double a = 1]) =>
        box.topLeft + Offset((x + j(a)) * s, (y + j(a)) * s);
    final path = Path();
    void m(Offset o) => path.moveTo(o.dx, o.dy);
    void l(Offset o) => path.lineTo(o.dx, o.dy);
    void q(Offset c, Offset e) => path.quadraticBezierTo(c.dx, c.dy, e.dx, e.dy);
    switch (glyph) {
      case PencilGlyph.chevron:
        m(p(8, 4.5));
        q(p(13, 8.5, 1.5), p(16.5, 12, 0.7));
        q(p(12.5, 15.5, 1.5), p(8.5, 19.8));
      case PencilGlyph.back:
        m(p(15.5, 3.8));
        q(p(10, 8), p(7, 12, 0.6));
        q(p(11, 16), p(15, 20.4));
      case PencilGlyph.check:
        m(p(4, 12.5));
        q(p(7, 14.5), p(9.3, 18.6, 0.6));
        q(p(12.5, 10, 1.5), p(20.5, 4.6));
      case PencilGlyph.plus:
        m(p(12, 4, 0.8));
        q(p(12.6, 12), p(11.8, 20, 0.8));
        m(p(4, 12.4, 0.8));
        q(p(12, 11.4), p(20.3, 12, 0.8));
      case PencilGlyph.close:
        m(p(5.5, 5.5));
        q(p(12, 12, 1.5), p(18.8, 18.6));
        m(p(18.4, 5.2));
        q(p(12, 12, 1.5), p(5.4, 18.8));
      case PencilGlyph.caret:
        m(p(5.5, 8.5));
        q(p(9, 12), p(12, 15.2, 0.6));
        q(p(15, 12), p(18.6, 8.2));
      case PencilGlyph.burst:
        m(p(4, 9));
        l(p(0, 6.5));
        m(p(9, 4.5));
        l(p(8, -0.5));
        m(p(14, 7));
        l(p(17.5, 2.5));
    }
    return path;
  }

  /// [build]'s path, built once per [key] (a record of everything that
  /// shapes it) and kept with the other recent pencil paths.
  static Path cached(Object key, Path Function() build) => _memo(key, build);

  /// [path] cut into dashes of [dash].$1 points with [dash].$2-point gaps.
  static Path dashed(Path path, (double, double) dash) {
    final (on, off) = dash;
    if (on <= 0 || off < 0) return path;
    final out = Path();
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += on + off) {
        out.addPath(m.extractPath(d, math.min(d + on, m.length)), Offset.zero);
      }
    }
    return out;
  }

  /// Strokes a two-pass pencil loop (or one pass, [passes] 1) round [rect]:
  /// the [width] line, then a half-width pass at 70 % with 1.5 × the wobble.
  /// Paths are cached by rect, radius, seed and [amp].
  static void strokeLoop(
    Canvas canvas,
    Rect rect, {
    required double radius,
    required Object seed,
    required Color color,
    double width = 1.6,
    double amp = 1,
    int passes = 2,
    (double, double)? dash,
  }) {
    if (rect.isEmpty) return;
    final s = seedOf(seed);
    Path built(double a, int k) => _memo(
          ('loop', rect, radius, k, a),
          () => loop(rect, radius: radius, seed: k, amp: a),
        );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    final first = built(amp, s);
    canvas.drawPath(dash == null ? first : dashed(first, dash), paint);
    if (passes > 1) {
      final second = built(amp * 1.5, s ^ 0x9E3779B9);
      canvas.drawPath(
        dash == null ? second : dashed(second, dash),
        paint
          ..color = color.withValues(alpha: color.a * 0.7)
          ..strokeWidth = width * 0.5,
      );
    }
  }

  /// Strokes a ruled pencil line from [x1] to [x2] at [y], one pass or two
  /// (the second 0.8 pt lower, half as wide, at 70 %). Cached.
  static void strokeRule(
    Canvas canvas,
    double x1,
    double x2,
    double y, {
    required Object seed,
    required Color color,
    double width = 1.6,
    double amp = 1,
    int passes = 2,
  }) {
    if (x2 <= x1) return;
    final s = seedOf(seed);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      _memo(('rule', x1, x2, y, s, amp), () => rule(x1, x2, y, seed: s, amp: amp)),
      paint,
    );
    if (passes > 1) {
      final k = s ^ 0x9E3779B9;
      final a = amp * 1.3;
      canvas.drawPath(
        _memo(
          ('rule', x1, x2, y + 0.8, k, a),
          () => rule(x1, x2, y + 0.8, seed: k, amp: a),
        ),
        paint
          ..color = color.withValues(alpha: color.a * 0.7)
          ..strokeWidth = width * 0.5,
      );
    }
  }

  /// Fills a highlighter [band] over [rect]. Cached by size and seed.
  static void fillBand(
    Canvas canvas,
    Rect rect, {
    required Object seed,
    required Color color,
  }) {
    if (rect.isEmpty) return;
    final s = seedOf(seed);
    final path = _memo(('band', rect.size, s), () => band(rect.size, seed: s));
    canvas.save();
    canvas.translate(rect.left, rect.top);
    canvas.drawPath(path, Paint()..color = color);
    canvas.restore();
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
final _cache = <_OutlineKey, Path>{};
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

/// Every other cached pencil path (loops, rules, bands, glyphs), kept apart
/// from [_cache] so the outline cache stays exactly as it is on the other
/// round 9 branches. Same size, same least-recently-used order.
final _paths = <Object, Path>{};

Path _memo(Object key, Path Function() build) {
  final hit = _paths.remove(key);
  if (hit != null) {
    _paths[key] = hit;
    return hit;
  }
  final path = build();
  _paths[key] = path;
  if (_paths.length > _cacheSize) _paths.remove(_paths.keys.first);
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
    this.dash,
    this.amp,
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

  /// Dashes: (on, off) in points, e.g. `(6, 4)` for the "+" tiles.
  final (double, double)? dash;

  /// When set, a rect or stadium is drawn as the R9-10 loop
  /// ([Pencil.loop]) with this wobble in points, in place of [wobble].
  final double? amp;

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

    final a = amp;
    if (a != null && shape != PencilShape.circle && progress >= 1) {
      Pencil.strokeLoop(
        canvas,
        rect,
        radius: shape == PencilShape.stadium ? rect.shortestSide / 2 : radius,
        seed: s,
        color: color,
        width: width,
        amp: a,
        passes: passes,
        dash: dash,
      );
      return;
    }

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

  void _stroke(Canvas canvas, Path whole, Paint paint) {
    final d = dash;
    final path = d == null ? whole : Pencil.dashed(whole, d);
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
      old.progress != progress ||
      old.dash != dash ||
      old.amp != amp;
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
    this.dash,
    this.amp,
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

  /// See [PencilPainter.dash] and [PencilPainter.amp].
  final (double, double)? dash;
  final double? amp;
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
        dash: dash,
        amp: amp,
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// A hand-drawn [glyph] where an Icon would go: the colour and size come from
/// the IconTheme unless given, so it works inside IconButton. Decorative
/// unless [semanticLabel] is set.
class PencilGlyphIcon extends StatelessWidget {
  const PencilGlyphIcon(
    this.glyph, {
    this.size,
    this.seed,
    this.color,
    this.width,
    this.semanticLabel,
    super.key,
  });

  final PencilGlyph glyph;

  /// Defaults to the IconTheme's size, else 20.
  final double? size;

  /// Defaults to the glyph's name: every close mark the same.
  final Object? seed;
  final Color? color;

  /// Stroke width in points; defaults to size / 12 (2 on the 24 grid).
  final double? width;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final side = size ?? theme.size ?? 20;
    final icon = SizedBox.square(
      dimension: side,
      child: CustomPaint(
        painter: PencilGlyphPainter(
          glyph: glyph,
          seed: seed ?? glyph.name,
          color: color ?? theme.color ?? context.snout.ink,
          width: width ?? side / 12,
        ),
      ),
    );
    final label = semanticLabel;
    if (label == null) return ExcludeSemantics(child: icon);
    return Semantics(label: label, child: ExcludeSemantics(child: icon));
  }
}

/// Paints a [PencilGlyph] filling its (square) box: the line, then a lighter
/// second pass shifted by up to 0.6 points (not for [PencilGlyph.burst]).
class PencilGlyphPainter extends CustomPainter {
  const PencilGlyphPainter({
    required this.glyph,
    required this.seed,
    required this.color,
    required this.width,
  });

  final PencilGlyph glyph;
  final Object seed;
  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (side <= 0) return;
    final box = Offset((size.width - side) / 2, (size.height - side) / 2) &
        Size.square(side);
    final s = Pencil.seedOf(seed);
    final path = _memo(
      ('glyph', glyph, box, s),
      () => Pencil.glyph(glyph, box, seed: s),
    );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, paint);
    if (glyph == PencilGlyph.burst) return;
    final rand = _Rand(s ^ 0x5BD1E995);
    final unit = side / 24;
    final shift = Offset(
      (rand.next() - 0.5) * 1.2 * unit,
      (rand.next() - 0.5) * 1.2 * unit,
    );
    canvas.drawPath(
      path.shift(shift),
      paint
        ..color = color.withValues(alpha: color.a * 0.55)
        ..strokeWidth = width * 0.45,
    );
  }

  @override
  bool shouldRepaint(PencilGlyphPainter old) =>
      old.glyph != glyph ||
      old.seed != seed ||
      old.color != color ||
      old.width != width;
}

/// A highlighter band behind [child]: rough-ended, filling the child's box
/// from [from] (a share of its height, 0 = the whole box) down.
class PencilBand extends StatelessWidget {
  const PencilBand({
    required this.seed,
    this.color,
    this.from = 0,
    this.child,
    super.key,
  });

  final Object seed;

  /// Defaults to the highlighter.
  final Color? color;
  final double from;
  final Widget? child;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: PencilBandPainter(
          seed: seed,
          color: color ?? context.snout.highlighter,
          from: from,
        ),
        child: child,
      );
}

class PencilBandPainter extends CustomPainter {
  const PencilBandPainter({
    required this.seed,
    required this.color,
    this.from = 0,
  });

  final Object seed;
  final Color color;
  final double from;

  @override
  void paint(Canvas canvas, Size size) {
    final top = size.height * from;
    Pencil.fillBand(
      canvas,
      Rect.fromLTRB(0, top, size.width, size.height),
      seed: seed,
      color: color,
    );
  }

  @override
  bool shouldRepaint(PencilBandPainter old) =>
      old.seed != seed || old.color != color || old.from != from;
}

/// Where a [PencilRulePainter] draws its line in the box.
enum PencilRuleAt { top, middle, bottom }

/// A ruled pencil line across the box: under a large title, over the tab
/// bar, between rows of a group.
class PencilRulePainter extends CustomPainter {
  const PencilRulePainter({
    required this.seed,
    required this.color,
    this.at = PencilRuleAt.bottom,
    this.width = 1.6,
    this.amp = 1,
    this.passes = 2,
    this.inset = 0,
  });

  final Object seed;
  final Color color;
  final PencilRuleAt at;
  final double width;
  final double amp;
  final int passes;

  /// Points in from the start (left) edge.
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    final y = switch (at) {
      PencilRuleAt.top => 0.0,
      PencilRuleAt.middle => size.height / 2,
      PencilRuleAt.bottom => size.height,
    };
    Pencil.strokeRule(
      canvas,
      inset,
      size.width,
      y,
      seed: seed,
      color: color,
      width: width,
      amp: amp,
      passes: passes,
    );
  }

  @override
  bool shouldRepaint(PencilRulePainter old) =>
      old.seed != seed ||
      old.color != color ||
      old.at != at ||
      old.width != width ||
      old.amp != amp ||
      old.passes != passes ||
      old.inset != inset;
}

/// A rounded-rect [OutlinedBorder] whose edge is the R9-10 pencil loop, for
/// the button and chip themes. The [side] gives the pencil's colour and width
/// (a state-dependent ButtonStyle.side greys it when disabled);
/// BorderSide.none draws no pencil. Clips, ink and fills use the clean
/// rounded rect, so a fill sits inside the wobble.
class PencilRRectBorder extends OutlinedBorder {
  const PencilRRectBorder({
    super.side,
    this.radius = 12,
    this.seed = 'pencil',
    this.amp = 1,
    this.passes = 2,
  });

  /// Corner radius; clamped to half the shorter side.
  final double radius;

  /// Mixed with the box's size, so different buttons wobble differently.
  final Object seed;
  final double amp;
  final int passes;

  double _radius(Rect rect) => math.min(radius, rect.shortestSide / 2);

  RRect _rrect(Rect rect) =>
      RRect.fromRectAndRadius(rect, Radius.circular(_radius(rect)));

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.strokeInset);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_rrect(rect).deflate(side.strokeInset));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_rrect(rect));

  @override
  bool get preferPaintInterior => true;

  @override
  void paintInterior(
    Canvas canvas,
    Rect rect,
    Paint paint, {
    TextDirection? textDirection,
  }) {
    canvas.drawRRect(_rrect(rect), paint);
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width <= 0) return;
    final box = rect.deflate(side.width / 2);
    Pencil.strokeLoop(
      canvas,
      box,
      radius: _radius(box),
      seed: '$seed:${rect.width.round()}x${rect.height.round()}',
      color: side.color,
      width: side.width,
      amp: amp,
      passes: passes,
    );
  }

  @override
  PencilRRectBorder copyWith({
    BorderSide? side,
    double? radius,
    Object? seed,
    double? amp,
    int? passes,
  }) =>
      PencilRRectBorder(
        side: side ?? this.side,
        radius: radius ?? this.radius,
        seed: seed ?? this.seed,
        amp: amp ?? this.amp,
        passes: passes ?? this.passes,
      );

  @override
  ShapeBorder scale(double t) => PencilRRectBorder(
        side: side.scale(t),
        radius: radius * t,
        seed: seed,
        amp: amp * t,
        passes: passes,
      );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is PencilRRectBorder) {
      return copyWith(side: BorderSide.lerp(a.side, side, t));
    }
    return super.lerpFrom(a, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    if (b is PencilRRectBorder) {
      return copyWith(side: BorderSide.lerp(side, b.side, t));
    }
    return super.lerpTo(b, t);
  }

  @override
  bool operator ==(Object other) =>
      other is PencilRRectBorder &&
      other.runtimeType == runtimeType &&
      other.side == side &&
      other.radius == radius &&
      other.seed == seed &&
      other.amp == amp &&
      other.passes == passes;

  @override
  int get hashCode => Object.hash(runtimeType, side, radius, seed, amp, passes);
}

/// [PencilRRectBorder] as a pill: the radius is half the height.
class PencilStadiumBorder extends PencilRRectBorder {
  const PencilStadiumBorder({
    super.side,
    super.seed,
    super.amp,
    super.passes,
  }) : super(radius: double.infinity);

  @override
  PencilStadiumBorder copyWith({
    BorderSide? side,
    double? radius,
    Object? seed,
    double? amp,
    int? passes,
  }) =>
      PencilStadiumBorder(
        side: side ?? this.side,
        seed: seed ?? this.seed,
        amp: amp ?? this.amp,
        passes: passes ?? this.passes,
      );

  @override
  ShapeBorder scale(double t) => PencilStadiumBorder(
        side: side.scale(t),
        seed: seed,
        amp: amp * t,
        passes: passes,
      );
}
