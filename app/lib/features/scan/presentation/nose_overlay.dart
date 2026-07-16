import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// Builds a dog-nose silhouette inscribed in [rect]: a wide, soft-shouldered
/// pad that tapers to a philtrum notch at the bottom. Symmetric by construction
/// (the right half mirrors the left), so it reads as a nose rather than a blob.
Path buildNosePath(Rect rect) {
  final w = rect.width;
  final h = rect.height;
  final x = rect.left;
  final y = rect.top;

  Offset p(double fx, double fy) => Offset(x + fx * w, y + fy * h);

  return Path()
    // Bottom centre — the philtrum notch.
    ..moveTo(p(0.5, 1.0).dx, p(0.5, 1.0).dy)
    // Down-left flank up to the left shoulder.
    ..cubicTo(p(0.30, 0.98).dx, p(0.30, 0.98).dy, p(0.02, 0.86).dx,
        p(0.02, 0.86).dy, p(0.01, 0.52).dx, p(0.01, 0.52).dy)
    // Left shoulder over the top to centre.
    ..cubicTo(p(0.0, 0.20).dx, p(0.0, 0.20).dy, p(0.20, 0.0).dx,
        p(0.20, 0.0).dy, p(0.5, 0.0).dx, p(0.5, 0.0).dy)
    // Mirror: top centre over the right shoulder.
    ..cubicTo(p(0.80, 0.0).dx, p(0.80, 0.0).dy, p(1.0, 0.20).dx,
        p(1.0, 0.20).dy, p(0.99, 0.52).dx, p(0.99, 0.52).dy)
    // Right flank back down to the notch.
    ..cubicTo(p(0.98, 0.86).dx, p(0.98, 0.86).dy, p(0.70, 0.98).dx,
        p(0.70, 0.98).dy, p(0.5, 1.0).dx, p(0.5, 1.0).dy)
    ..close();
}

/// One nostril, as a teardrop oval canted away from the centre line.
Path _nostrilPath(Rect rect, {required bool left}) {
  final w = rect.width;
  final h = rect.height;
  final cx = rect.left + (left ? 0.30 : 0.70) * w;
  final cy = rect.top + 0.46 * h;
  final oval = Rect.fromCenter(
    center: Offset(cx, cy),
    width: 0.17 * w,
    height: 0.26 * h,
  );
  final path = Path()..addOval(oval);
  // Cant outward ~18°, mirrored per side.
  final angle = (left ? -1 : 1) * 0.32;
  final matrix = Matrix4.identity()
    ..translateByDouble(cx, cy, 0, 1)
    ..rotateZ(angle)
    ..translateByDouble(-cx, -cy, 0, 1);
  return path.transform(matrix.storage);
}

/// The scan viewfinder overlay: a dimming scrim with a nose-shaped hole, the
/// nose outline, nostrils, philtrum, and a steadiness progress arc.
///
/// **What [steadiness] means, and what it does not.** It is the fraction of the
/// hold-still window the *scene* has been visually stable for — computed from
/// frame-to-frame luminance change. It is **not** nose detection: nothing here
/// knows whether a nose (or a doorknob) is inside the reticle. There is no
/// on-device detector yet (F-008 lands at M2), so the reticle is an aiming
/// guide that trusts the human, and the copy must never claim otherwise
/// (Principle 5 · TD-BETA-NOSE).
class NoseOverlayPainter extends CustomPainter {
  const NoseOverlayPainter({required this.steadiness});

  /// 0.0 → 1.0. At 1.0 the caller freezes the frame and scans.
  final double steadiness;

  /// The reticle's rect for a given viewport — also used for hit-framing copy.
  static Rect reticleRect(Size size) {
    final width = size.width * 0.62;
    final height = width * 0.82;
    return Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.46),
      width: width,
      height: height,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = reticleRect(size);
    final nose = buildNosePath(rect);

    // Scrim everywhere except inside the nose — the hole *is* the instruction.
    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );
    canvas.drawPath(nose, Paint()..blendMode = BlendMode.clear);
    canvas.restore();

    final settled = steadiness >= 1.0;
    final outlineColour = settled ? AppColors.clover : Colors.white;

    // Nose outline.
    canvas.drawPath(
      nose,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeJoin = StrokeJoin.round
        ..color = outlineColour.withValues(alpha: 0.95),
    );

    // Nostrils + philtrum: guides for *how close* to get. Thin, so they read as
    // hints rather than as something to line up exactly.
    final hint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = outlineColour.withValues(alpha: 0.55);
    canvas.drawPath(_nostrilPath(rect, left: true), hint);
    canvas.drawPath(_nostrilPath(rect, left: false), hint);
    canvas.drawLine(
      Offset(rect.center.dx, rect.top + rect.height * 0.66),
      Offset(rect.center.dx, rect.bottom - rect.height * 0.02),
      hint,
    );

    // Steadiness arc, sweeping clockwise from 12 o'clock around the reticle.
    if (steadiness > 0) {
      final arcRect = rect.inflate(rect.width * 0.09);
      canvas.drawArc(
        arcRect,
        -math.pi / 2,
        2 * math.pi * steadiness.clamp(0.0, 1.0),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round
          ..color = settled ? AppColors.clover : AppColors.honey,
      );
    }
  }

  @override
  bool shouldRepaint(NoseOverlayPainter oldDelegate) =>
      oldDelegate.steadiness != steadiness;
}
