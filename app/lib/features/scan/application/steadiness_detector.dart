import 'dart:typed_data';

/// Decides when the viewfinder has been held still long enough to capture.
///
/// **This detects stillness, not noses.** It compares the luminance of
/// consecutive camera frames: when little changes, the phone and the dog are
/// both holding steady, which is exactly when a macro shot is worth taking. It
/// has no idea what is in the frame — a nose, a paw, or a wall all read the
/// same. Real subject detection needs the F-008 detector (M2); until then the
/// reticle is an aiming guide and the human is the classifier (TD-BETA-NOSE,
/// [Principle 5](docs/01-product/product-principles.md)).
///
/// Pure Dart on purpose: no camera, no plugins, so the capture rule is unit
/// testable (Testing Strategy — logic out of widgets).
class SteadinessDetector {
  SteadinessDetector({
    this.threshold = 6.0,
    this.framesToSettle = 9,
    this.sampleStride = 97,
  });

  /// Mean absolute luminance delta (0–255) below which a frame counts as still.
  /// ~6 tolerates sensor noise and hand tremor but not a moving dog.
  final double threshold;

  /// Consecutive still frames required. At ~15–30 fps this is roughly a third
  /// to two thirds of a second — long enough to mean "held", short enough that
  /// a street dog doesn't leave first.
  final int framesToSettle;

  /// Sample every Nth byte. A prime stride avoids aliasing against the image's
  /// row width, which would otherwise sample one column and miss motion.
  final int sampleStride;

  Uint8List? _previous;
  int _stillFrames = 0;

  /// 0.0 → 1.0. Reaches 1.0 when [framesToSettle] consecutive still frames land.
  double get steadiness =>
      (_stillFrames / framesToSettle).clamp(0.0, 1.0).toDouble();

  bool get isSettled => _stillFrames >= framesToSettle;

  /// Feeds one frame's luminance plane (the Y plane of YUV420, or any 8-bit
  /// greyscale). Returns the updated [steadiness].
  double addFrame(Uint8List luma) {
    final sample = _subsample(luma);
    final previous = _previous;
    _previous = sample;

    // First frame, or a resolution change: nothing to compare against yet.
    if (previous == null || previous.length != sample.length) {
      _stillFrames = 0;
      return steadiness;
    }

    var total = 0;
    for (var i = 0; i < sample.length; i++) {
      total += (sample[i] - previous[i]).abs();
    }
    final meanDelta = total / sample.length;

    if (meanDelta <= threshold) {
      _stillFrames++;
    } else {
      // Any real movement restarts the hold — a half-steady shot is a blurry
      // one, and a blurry nose archive answers VQ4 with a false "no".
      _stillFrames = 0;
    }
    return steadiness;
  }

  Uint8List _subsample(Uint8List luma) {
    final count = (luma.length / sampleStride).floor();
    final out = Uint8List(count);
    for (var i = 0; i < count; i++) {
      out[i] = luma[i * sampleStride];
    }
    return out;
  }

  /// Forgets history — call when the preview restarts or after a capture.
  void reset() {
    _previous = null;
    _stillFrames = 0;
  }
}
