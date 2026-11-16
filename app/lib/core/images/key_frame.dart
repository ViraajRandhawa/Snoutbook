import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// How a dog's key photo is framed (data-model.md § dogs `keyPhotoCrop` /
/// `keyPhotoFocus`). Every number is a fraction 0..1 of the photo as stored,
/// top-left origin, so the frame survives any resize of the photo.
///
/// The frame is 4:3 for a landscape photo and 3:4 for a portrait one
/// ([aspectFor]); [focusX]/[focusY] is its centre, which is what other
/// surfaces use to aim a cover-crop of the same photo.
@immutable
class KeyFrame {
  const KeyFrame({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
  });

  final double x;
  final double y;
  final double w;
  final double h;

  double get focusX => x + w / 2;
  double get focusY => y + h / 2;

  /// Width / height of the frame for a photo of [width] × [height] pixels.
  static double aspectFor(int width, int height) =>
      width >= height ? 4 / 3 : 3 / 4;

  /// The frame [zoom] times smaller than the largest that fits, centred as
  /// near ([focusX], [focusY]) as the photo's edges allow.
  factory KeyFrame.around(
    int width,
    int height, {
    double focusX = 0.5,
    double focusY = 0.5,
    double zoom = 1,
  }) {
    final aspect = aspectFor(width, height);
    var fw = width.toDouble();
    var fh = fw / aspect;
    if (fh > height) {
      fh = height.toDouble();
      fw = fh * aspect;
    }
    final w = fw / zoom / width;
    final h = fh / zoom / height;
    return KeyFrame(
      x: (focusX - w / 2).clamp(0.0, 1 - w),
      y: (focusY - h / 2).clamp(0.0, 1 - h),
      w: w,
      h: h,
    );
  }

  static double _r(double v) => (v * 10000).roundToDouble() / 10000;

  /// The `keyPhotoCrop` map, rounded to 4 places (a tenth of a pixel on a
  /// 1280 px photo).
  Map<String, double> toCrop() =>
      {'x': _r(x), 'y': _r(y), 'w': _r(w), 'h': _r(h)};

  /// The `keyPhotoFocus` map.
  Map<String, double> toFocus() => {'x': _r(focusX), 'y': _r(focusY)};

  /// Reads a stored `keyPhotoCrop`; null for anything malformed, so a bad
  /// value falls back to the centre like a dog that never had one.
  static KeyFrame? fromCrop(Object? raw) {
    if (raw is! Map) return null;
    double? f(String k) {
      final v = raw[k];
      return v is num && v >= 0 && v <= 1 ? v.toDouble() : null;
    }

    final x = f('x'), y = f('y'), w = f('w'), h = f('h');
    if (x == null || y == null || w == null || h == null) return null;
    if (w == 0 || h == 0) return null;
    return KeyFrame(x: x, y: y, w: w, h: h);
  }

  @override
  bool operator ==(Object other) =>
      other is KeyFrame &&
      other.x == x &&
      other.y == y &&
      other.w == w &&
      other.h == h;

  @override
  int get hashCode => Object.hash(x, y, w, h);

  @override
  String toString() => 'KeyFrame($x, $y, $w × $h)';
}

/// Pixel width and height of a JPEG, read from its frame header without
/// decoding the image. Null when [bytes] isn't a JPEG this can read.
({int width, int height})? jpegSize(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
  var i = 2;
  while (i + 9 < bytes.length) {
    if (bytes[i] != 0xFF) return null;
    final marker = bytes[i + 1];
    if (marker == 0xFF) {
      i++;
      continue;
    }
    // Start-of-frame markers carry the size; C4, C8 and CC are not frames.
    final isFrame = marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isFrame) {
      final height = bytes[i + 5] << 8 | bytes[i + 6];
      final width = bytes[i + 7] << 8 | bytes[i + 8];
      return width > 0 && height > 0 ? (width: width, height: height) : null;
    }
    final length = bytes[i + 2] << 8 | bytes[i + 3];
    if (length < 2) return null;
    i += 2 + length;
  }
  return null;
}
