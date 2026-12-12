import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;

import 'dog_vision.dart';

/// The scan upload when the phone has already found the dog (ADR-0025): a square
/// crop around it instead of the whole photo, plus the box for the AI service.
///
/// The pad is wider than the server's own 10% on purpose: the server pads and
/// squares the box again *inside* this crop, so the crop must hold that whole
/// square in real pixels. Native resolution (no downscale): the server's blur
/// gate is calibrated at this scale. Quality 90 rather than the app's usual 80,
/// because this is a second JPEG pass and each pass softens the edges the blur
/// gate measures.
const double kScanCropPad = 0.25;
const int kScanCropQuality = 90;

@immutable
class ScanUpload {
  const ScanUpload({required this.jpeg, required this.clientDetection});

  final Uint8List jpeg;

  /// The `clientDetection` form field of `POST /v1/analyze` (api-spec.md).
  final String clientDetection;
}

typedef ScanCropRequest = ({Uint8List jpeg, DogBox box});

/// Crops [ScanCropRequest.jpeg] (a normalized photo) to a square around the dog.
/// Null when the photo can't be decoded or the crop would be degenerate; the
/// caller then sends the whole photo the old way. Top-level so it can run in
/// `compute`.
ScanUpload? cropForScan(ScanCropRequest request) {
  img.Image? image;
  try {
    image = img.decodeJpg(request.jpeg);
  } on Object {
    image = null;
  }
  if (image == null) return null;

  final width = image.width.toDouble();
  final height = image.height.toDouble();
  final b = request.box;
  final bx = b.x * width, by = b.y * height, bw = b.w * width, bh = b.h * height;
  final dx = bw * kScanCropPad, dy = bh * kScanCropPad;

  // Grow the padded box to a square, then slide it back inside the frame
  // (the same shape as the server's `_squared_crop`).
  var side = math.max(bw + 2 * dx, bh + 2 * dy);
  side = math.min(side, math.min(width, height));
  final centreX = bx + bw / 2, centreY = by + bh / 2;
  final left = (centreX - side / 2).clamp(0.0, width - side).floor();
  final top = (centreY - side / 2).clamp(0.0, height - side).floor();
  final s = side.floor();
  if (s < 3) return null;

  final crop = img.copyCrop(image, x: left, y: top, width: s, height: s);
  crop.exif = img.ExifData();
  final jpeg = Uint8List.fromList(img.encodeJpg(crop, quality: kScanCropQuality));

  double unit(double v) => v.clamp(0.0, 1.0);
  final x = unit((bx - left) / s), y = unit((by - top) / s);
  final w = math.min(unit(bw / s), 1 - x), h = math.min(unit(bh / s), 1 - y);
  final detection = jsonEncode(<String, Object>{
    'source': 'apple-vision',
    'confidence': b.confidence,
    'bbox': [x, y, w, h],
    'frameArea': b.area,
  });
  return ScanUpload(jpeg: jpeg, clientDetection: detection);
}

/// Runs [cropForScan] off the UI isolate. A provider so tests can swap it.
final scanCropperProvider = Provider<Future<ScanUpload?> Function(ScanCropRequest)>(
  (ref) => (request) => compute(cropForScan, request),
);
