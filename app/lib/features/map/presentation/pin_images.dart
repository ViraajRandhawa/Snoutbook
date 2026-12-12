import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../../core/widgets/notebook/pencil.dart';

/// The size of a photo pin in logical pixels: a round frame with a short tail
/// whose tip is the dog's place (the symbol's bottom anchor).
const kPinWidth = 46.0;
const kPinHeight = 56.0;
const _radius = 20.0;
const _centre = ui.Offset(kPinWidth / 2, _radius + 3);

/// Colours of a pin; street and pet pins differ only in the ring.
typedef PinColors = ({ui.Color ring, ui.Color paper, ui.Color mount, ui.Color ink});

/// A round photo pin as PNG bytes, drawn at [pixelRatio] (MapLibre on iOS
/// reads added images at the screen's scale).
///
/// [thumbBase64] is the pin's stored thumbnail. Snoutbook 2 makes it from the
/// owner's key-photo frame, which is centred on the dog's face; older pins
/// were made from the whole hero photo, and its centre is used (a cover crop).
/// With no usable thumbnail the frame holds the name's first letter.
Future<Uint8List> renderPhotoPin({
  required String? thumbBase64,
  required String name,
  required PinColors colors,
  required double ringWidth,
  double pixelRatio = 3,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..scale(pixelRatio);

  // Tail, then frame, so the tail tucks under the ring.
  final tail = ui.Path()
    ..moveTo(_centre.dx - 7, _centre.dy + _radius - 2)
    ..lineTo(_centre.dx + 7, _centre.dy + _radius - 2)
    ..lineTo(_centre.dx, kPinHeight - 1)
    ..close();
  canvas
    ..drawPath(tail, ui.Paint()..color = colors.ring)
    ..drawCircle(_centre, _radius + 1.5, ui.Paint()..color = colors.paper)
    ..drawCircle(_centre, _radius, ui.Paint()..color = colors.mount);

  final photo = await _decode(thumbBase64);
  final circle = ui.Rect.fromCircle(center: _centre, radius: _radius);
  if (photo != null) {
    canvas
      ..save()
      ..clipPath(ui.Path()..addOval(circle));
    paintImage(
      canvas: canvas,
      rect: circle,
      image: photo,
      fit: BoxFit.cover,
      filterQuality: ui.FilterQuality.medium,
    );
    canvas.restore();
    photo.dispose();
  } else {
    final letter = name.trim().isEmpty
        ? '?'
        : String.fromCharCode(name.trim().runes.first).toUpperCase();
    final tp = TextPainter(
      text: TextSpan(
        text: letter,
        style: TextStyle(
            color: colors.ink, fontSize: 18, fontWeight: ui.FontWeight.w700),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    tp.paint(canvas, _centre - ui.Offset(tp.width / 2, tp.height / 2));
    tp.dispose();
  }

  // The ring in pencil (R9-10): one seeded pass, then a light one inside.
  final ring = ui.Path()..addOval(circle);
  final stroke = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeCap = ui.StrokeCap.round
    ..strokeWidth = ringWidth
    ..color = colors.ring;
  canvas
    ..drawPath(Pencil.outline(ring, seed: 'pin-$name'), stroke)
    ..drawPath(
      Pencil.outline(ring, seed: 'pin2-$name', wobble: 0.045, inset: 1),
      stroke
        ..strokeWidth = ringWidth * 0.5
        ..color = colors.ring.withValues(alpha: colors.ring.a * 0.7),
    );

  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (kPinWidth * pixelRatio).ceil(),
    (kPinHeight * pixelRatio).ceil(),
  );
  picture.dispose();
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

Future<ui.Image?> _decode(String? base64) async {
  if (base64 == null || base64.isEmpty) return null;
  try {
    final codec = await ui.instantiateImageCodec(
      base64Decode(base64),
      targetWidth: math.max(1, (_radius * 2 * 3).round()),
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  } catch (_) {
    return null; // a junk thumbnail gives a letter, not a crash
  }
}

/// The size of a paw stamp on the walk's trail, in logical pixels.
const kPawSize = 16.0;

/// A paw print stamped in [color] (the trail's ink), toes pointing up, as PNG
/// bytes at [pixelRatio]. Laid along the walk's line, turned to face the way
/// you walk.
Future<Uint8List> renderPawStamp({
  required ui.Color color,
  double pixelRatio = 3,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..scale(pixelRatio);
  final ink = ui.Paint()..color = color;
  const s = kPawSize;
  // The pad: a soft, wide oval in the lower half.
  canvas.drawOval(
    ui.Rect.fromCenter(
        center: const ui.Offset(s / 2, s * 0.68), width: s * 0.5, height: s * 0.4),
    ink,
  );
  // Four toes on an arc above it, the outer two lower.
  const toes = [(-0.31, 0.42), (-0.12, 0.22), (0.12, 0.22), (0.31, 0.42)];
  for (final (dx, y) in toes) {
    canvas.drawOval(
      ui.Rect.fromCenter(
          center: ui.Offset(s / 2 + dx * s, y * s),
          width: s * 0.17,
          height: s * 0.22),
      ink,
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (s * pixelRatio).ceil(),
    (s * pixelRatio).ceil(),
  );
  picture.dispose();
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}
