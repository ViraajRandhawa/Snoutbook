import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../widgets/notebook/pencil.dart';

/// The thin dark halo under cream pencil over the live preview (R9-10), so a
/// stroke reads on a white dog as well as a black one.
const Color kCamHalo = Color(0xCC000000);

/// Text shadows giving cream words over the preview the same halo.
const List<Shadow> kCamTextHalo = [
  Shadow(color: kCamHalo, blurRadius: 2.5),
  Shadow(color: Color(0x66000000), blurRadius: 6),
];

/// Strokes [path] in [paint], over a blurred dark copy when [halo].
void strokeCamPath(Canvas canvas, Path path, Paint paint, {bool halo = true}) {
  if (halo) {
    canvas.drawPath(
      path,
      Paint()
        ..color = kCamHalo.withValues(alpha: kCamHalo.a * paint.color.a)
        ..style = PaintingStyle.stroke
        ..strokeWidth = paint.strokeWidth + 1.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.0),
    );
  }
  canvas.drawPath(path, paint);
}

/// [path] cut into [dash] on, [dash] off pieces along its length.
Path dashed(Path path, double dash) {
  final out = Path();
  for (final ui.PathMetric m in path.computeMetrics()) {
    var at = 0.0;
    while (at < m.length) {
      out.addPath(m.extractPath(at, math.min(at + dash, m.length)), Offset.zero);
      at += dash * 2;
    }
  }
  return out;
}

/// sb16's pencil ([Pencil.outline]) for the camera: the same seeded strokes
/// as [PencilPainter], plus a dark halo for the preview and an optional dash
/// (the empty photo slot). Static: it repaints only when its size or a
/// field changes, never with the preview.
class CamPencilPainter extends CustomPainter {
  const CamPencilPainter({
    required this.seed,
    required this.color,
    this.shape = PencilShape.circle,
    this.width = 1.6,
    this.passes = 2,
    this.radius = 4,
    this.wobble = 0.03,
    this.fill,
    this.fillInset,
    this.dash,
    this.halo = true,
  });

  final Object seed;
  final Color color;
  final PencilShape shape;
  final double width;

  /// 1: one stroke; 2: a second, lighter pass a hair inside.
  final int passes;
  final double radius;
  final double wobble;

  /// Painted inside the outline first (the live chip's dot).
  final Color? fill;
  final double? fillInset;

  /// On/off length of a dashed outline; null draws it solid.
  final double? dash;

  /// The dark halo: on over the preview, off on paper.
  final bool halo;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(width * 1.5);
    if (rect.isEmpty) return;
    final f = fill;
    if (f != null) {
      final inner = rect.deflate(fillInset ?? width * 0.3);
      if (!inner.isEmpty) {
        canvas.drawPath(Pencil.shapePath(shape, inner, radius: radius), Paint()..color = f);
      }
    }
    final clean = Pencil.shapePath(shape, rect, radius: radius);
    final s = Pencil.seedOf(seed);
    for (var pass = 0; pass < passes; pass++) {
      var path = Pencil.outline(
        clean,
        seed: pass == 0 ? s : s ^ 0x9E3779B9,
        wobble: pass == 0 ? wobble : wobble * 1.5,
        inset: pass == 0 ? 0 : 1.5,
      );
      final d = dash;
      if (d != null) path = dashed(path, d);
      strokeCamPath(
        canvas,
        path,
        Paint()
          ..color = pass == 0 ? color : color.withValues(alpha: color.a * 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = pass == 0 ? width : width * 0.5
          ..strokeCap = StrokeCap.round,
        halo: halo,
      );
    }
  }

  @override
  bool shouldRepaint(CamPencilPainter old) =>
      old.seed != seed ||
      old.color != color ||
      old.shape != shape ||
      old.width != width ||
      old.passes != passes ||
      old.radius != radius ||
      old.wobble != wobble ||
      old.fill != fill ||
      old.fillInset != fillInset ||
      old.dash != dash ||
      old.halo != halo;
}

/// [child] with a [CamPencilPainter] drawn over it.
class CamPencil extends StatelessWidget {
  const CamPencil({required this.painter, this.child, super.key});

  final CamPencilPainter painter;
  final Widget? child;

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: painter,
        child: child,
      );
}

/// Pencil lines through [points] in order (a bracket, a stroke of the cross),
/// one [Pencil.line] per leg so each leg shakes on its own.
Path pencilPolyline(List<Offset> points, {required Object seed, double jitter = 0.6}) {
  final path = Path();
  for (var i = 0; i < points.length - 1; i++) {
    path.addPath(Pencil.line(points[i], points[i + 1], seed: '$seed/$i', jitter: jitter), Offset.zero);
  }
  return path;
}
