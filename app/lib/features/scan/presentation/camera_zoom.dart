/// Zoom for the scan camera: pinch anywhere, or tap 1× / 2×.
///
/// Pure state, no camera: the view reads the lens's range once after the
/// controller starts and sends [level] to `setZoomLevel` whenever it changes.
class CameraZoom {
  CameraZoom({required this.min, required double max})
      : // Past this the crop is digital mush that no embedder can use, so the
        // pinch stops here even when the lens reports more.
        max = max.clamp(min, min * maxUseful).toDouble(),
        _level = min;

  /// The widest the pinch goes, as a multiple of the lens's own minimum.
  static const double maxUseful = 8;

  final double min;
  final double max;

  double _level;
  double _pinchStart = 1;

  double get level => _level;

  /// The 1× / 2× buttons, only for the presets this lens can reach.
  List<double> get presets => [
        for (final p in const [1.0, 2.0])
          if (p * min <= max + 1e-6) p * min,
      ];

  /// True when there is anything to zoom: some lenses report 1.0 to 1.0.
  bool get canZoom => max - min > 0.01;

  void startPinch() => _pinchStart = _level;

  /// Returns true when the level moved enough to send to the camera.
  bool pinch(double scale) => _set(_pinchStart * scale);

  bool select(double preset) => _set(preset);

  bool _set(double value) {
    final next = value.clamp(min, max).toDouble();
    if ((next - _level).abs() < 0.01) return false;
    _level = next;
    return true;
  }

  /// "1×", "2×", "1.4×": one decimal only between whole steps.
  String get label {
    final x = _level / min;
    final rounded = (x * 10).round() / 10;
    return rounded == rounded.roundToDouble()
        ? '${rounded.toInt()}×'
        : '${rounded.toStringAsFixed(1)}×';
  }

  /// Which preset button to light up, if any.
  bool isAt(double preset) => (_level - preset).abs() < 0.05;
}
