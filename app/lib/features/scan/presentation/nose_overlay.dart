import 'package:flutter/material.dart';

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

/// The scan viewfinder overlay: a dimming scrim with a nose-shaped hole, plus
/// the nose outline, nostrils, and philtrum as framing hints.
///
/// **Purely static.** Nothing here detects a nose (or anything else) — there
/// is no on-device detector (F-008 is server-side, M2), so this is an aiming
/// guide the human interprets, never a claim of detection (Principle 5 ·
/// TD-BETA-NOSE). An earlier version added a "steadiness" glow/arc that lit
/// up from frame-to-frame stillness alone — visually implying detection that
/// didn't exist, and triggering on *any* held-still scene. Removed 2026-07-25.
class NoseOverlayPainter extends CustomPainter {
  const NoseOverlayPainter();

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

    // Nose outline — always white; nothing to signal, so nothing changes it.
    canvas.drawPath(
      nose,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white.withValues(alpha: 0.95),
    );

    // Nostrils + philtrum: guides for *how close* to get. Thin, so they read as
    // hints rather than as something to line up exactly.
    final hint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = Colors.white.withValues(alpha: 0.55);
    canvas.drawPath(_nostrilPath(rect, left: true), hint);
    canvas.drawPath(_nostrilPath(rect, left: false), hint);
    canvas.drawLine(
      Offset(rect.center.dx, rect.top + rect.height * 0.66),
      Offset(rect.center.dx, rect.bottom - rect.height * 0.02),
      hint,
    );
  }

  @override
  bool shouldRepaint(NoseOverlayPainter oldDelegate) => false;
}
