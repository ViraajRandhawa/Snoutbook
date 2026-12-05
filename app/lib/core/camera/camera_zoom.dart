/// Zoom for the camera, the way the iOS camera does it: one zoom number from
/// `.5×` (when the phone has an ultra-wide lens) up to [kMaxCameraZoom], pinch
/// anywhere, or tap a preset.
///
/// Pure state, no camera: the view sends [factor] to the [lens] it names with
/// `setZoomLevel`, and switches lenses when [lens] changes. The ultra-wide
/// lens is a separate camera on iPhone (camera_avfoundation lists it with
/// `CameraLensType.ultraWide`), so going below 1× switches cameras.
library;

/// Past this the crop is digital mush the embedder can't use.
const double kMaxCameraZoom = 10;

/// What the ultra-wide sees, in units of the main lens (13 mm vs 26 mm on every
/// iPhone with one).
const double kUltraWideScale = 0.5;

/// The lens a zoom level is taken with.
enum ZoomLens { wide, ultraWide }

/// The factor range one lens reports (`getMin/MaxZoomLevel`).
typedef LensRange = ({double min, double max});

class CameraZoom {
  CameraZoom({required LensRange wide, LensRange? ultraWide})
      : _wide = wide,
        _ultra = ultraWide,
        min = ultraWide != null
            ? kUltraWideScale * ultraWide.min
            : wide.min,
        max = _maxFor(wide),
        _level = wide.min <= 1 && wide.max >= 1 ? 1 : wide.min;

  static double _maxFor(LensRange wide) =>
      wide.max.clamp(wide.min, kMaxCameraZoom).toDouble();

  final LensRange _wide;
  final LensRange? _ultra;

  /// The zoom range in display units (1 = the main lens, unzoomed).
  final double min;
  final double max;

  double _level;
  double _pinchStart = 1;
  ZoomLens _lens = ZoomLens.wide;

  /// The zoom in display units: 0.5, 1, 1.7, 3 …
  double get level => _level;

  /// The lens this level is taken with.
  ZoomLens get lens => _lens;

  bool get hasUltraWide => _ultra != null;

  /// What to send to the current lens's `setZoomLevel`.
  double get factor {
    final ultra = _ultra;
    if (_lens == ZoomLens.ultraWide && ultra != null) {
      return (_level / kUltraWideScale).clamp(ultra.min, ultra.max).toDouble();
    }
    return _level.clamp(_wide.min, _wide.max).toDouble();
  }

  /// True when there is anything to zoom: some lenses report 1.0 to 1.0.
  bool get canZoom => max - min > 0.01;

  /// The pills above the shutter: `.5` (only with an ultra-wide, or a main
  /// lens that goes below 1×, as on some Android phones), `1×`, `2`, `3`,
  /// each only when reachable.
  List<double> get presets => [
        if (min < 0.95) min,
        for (final p in const [1.0, 2.0, 3.0])
          if (p >= min - 1e-6 && p <= max + 1e-6) p,
      ];

  /// The pill to light: the highest preset at or below the level.
  double? get litPreset {
    double? lit;
    for (final p in presets) {
      if (p <= _level + 0.05) lit = p;
    }
    return lit ?? (presets.isEmpty ? null : presets.first);
  }

  void startPinch() => _pinchStart = _level;

  /// Returns true when the level moved enough to send to the camera.
  bool pinch(double scale) => _set(_pinchStart * scale);

  bool select(double preset) => _set(preset);

  /// Double tap: 1× ⇄ 2× (2× when it can't reach 2, nothing).
  bool toggle() => _set(_level < 1.95 ? 2 : 1);

  bool _set(double value) {
    final next = value.clamp(min, max).toDouble();
    final lens = _lensFor(next);
    if ((next - _level).abs() < 0.01 && lens == _lens) return false;
    _level = next;
    _lens = lens;
    return true;
  }

  /// Hysteresis around 1×, so a pinch resting there doesn't flip cameras back
  /// and forth: down to the ultra-wide below 0.97, back up at 1.0.
  ZoomLens _lensFor(double level) {
    if (_ultra == null) return ZoomLens.wide;
    if (_lens == ZoomLens.wide) {
      return level < 0.97 ? ZoomLens.ultraWide : ZoomLens.wide;
    }
    return level >= 1.0 ? ZoomLens.wide : ZoomLens.ultraWide;
  }

  /// The lit pill's text: "1×", "1.7×", ".5×".
  String get label => '${_short(_level)}×';

  /// An unlit pill's text: ".5", "1×", "2", "3" (the iOS camera's style).
  static String presetLabel(double preset) =>
      preset == 1 ? '1×' : _short(preset);

  /// One decimal only between whole steps, and no leading zero below 1.
  static String _short(double x) {
    final rounded = (x * 10).round() / 10;
    final text = rounded == rounded.roundToDouble()
        ? '${rounded.toInt()}'
        : rounded.toStringAsFixed(1);
    return text.startsWith('0.') ? text.substring(1) : text;
  }

  /// Whether [preset] is the pill to light.
  bool isLit(double preset) => litPreset == preset;
}
