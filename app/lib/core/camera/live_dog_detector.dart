import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../images/dog_vision.dart';
import 'dog_aim.dart';
import 'dog_presence.dart';

/// At most one preview frame per this gap goes to Vision (~5.5 a second, spec
/// 3.1: 4–6 fps). With Vision's ~30–60 ms a dog shows up on the chip within
/// about 250 ms of entering the frame.
const Duration kLiveFrameGap = Duration(milliseconds: 180);

/// Feeds the camera's streamed preview frames to Vision a few times a second
/// and keeps the live chip's word ("Dog in frame" / "No dog yet").
///
/// Frames the camera sends in between are dropped at once, before any copy:
/// one in flight, one per [kLiveFrameGap]. iOS only (Apple Vision); elsewhere
/// [supported] is false and the camera hides the chip.
class LiveDogDetector {
  LiveDogDetector({required this.onChanged, this.onAim, MethodChannel? channel})
      : _channel = channel ?? ChannelDogVision.channel;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// The chip's word changed.
  final ValueChanged<bool> onChanged;

  /// There is something new to say about where the dog is.
  final ValueChanged<DogAim>? onAim;

  final MethodChannel _channel;
  final Stopwatch _clock = Stopwatch()..start();
  final DogPresence _presence = DogPresence();
  final AimVoice _aim = AimVoice();

  bool _busy = false;
  bool _broken = false;
  bool _active = true;
  Duration? _lastSent;
  Timer? _letGo;

  // Debug timing (spec: log the chip latency).
  int _frames = 0;
  double _visionMs = 0;
  double _roundTripMs = 0;

  bool get dogInFrame => _presence.dogInFrame;

  /// The camera plugin's `startImageStream` callback.
  void onFrame(CameraImage image) {
    if (!_active || _busy || _broken) return;
    final now = _clock.elapsed;
    final last = _lastSent;
    if (last != null && now - last < kLiveFrameGap) return;
    _busy = true;
    _lastSent = now;
    unawaited(_send(image, now));
  }

  Future<void> _send(CameraImage image, Duration sentAt) async {
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('frame', {
        'width': image.width,
        'height': image.height,
        'format': image.format.raw,
        'planes': [
          for (final p in image.planes)
            {'bytes': p.bytes, 'bytesPerRow': p.bytesPerRow},
        ],
      }).timeout(const Duration(seconds: 1));
      if (!_active) return;
      final dog = liveDog(raw);
      final at = _clock.elapsed;
      if (kDebugMode) _log(raw, at - sentAt);
      if (dog == null) return;
      if (_presence.frame(dogArea: dog.area, at: at)) onChanged(_presence.dogInFrame);
      if (_aim.frame(dog, at: at)) onAim?.call(_aim.said);
      _armLetGo();
    } on MissingPluginException {
      _broken = true;
    } on PlatformException {
      // One bad frame; the next one tries again.
    } on TimeoutException {
      // Vision is slow on this frame; the chip keeps its word.
    } finally {
      _busy = false;
    }
  }

  /// If frames stop coming (Vision stalls, the stream stops), a shown dog still
  /// goes once it is stale, and so does what was said about it.
  void _armLetGo() {
    _letGo?.cancel();
    if (!_presence.dogInFrame && !_aim.waiting) return;
    _letGo = Timer(kDogChipDebounce + const Duration(milliseconds: 20), () {
      if (_active && _presence.tick(_clock.elapsed)) {
        onChanged(_presence.dogInFrame);
      }
      if (_active && _aim.tick(_clock.elapsed)) onAim?.call(_aim.said);
      if (_active) _armLetGo();
    });
  }

  void _log(Map<String, Object?>? raw, Duration roundTrip) {
    final vision = raw?['ms'];
    _frames++;
    if (vision is num) _visionMs += vision;
    _roundTripMs += roundTrip.inMicroseconds / 1000;
    if (_frames % 25 == 0) {
      debugPrint('dog chip: ${_frames ~/ 1} frames, '
          'vision ${(_visionMs / _frames).toStringAsFixed(1)} ms, '
          'round trip ${(_roundTripMs / _frames).toStringAsFixed(1)} ms, '
          'worst-case chip latency ~'
          '${(kLiveFrameGap.inMilliseconds + _roundTripMs / _frames).round()} ms');
    }
  }

  /// The camera stopped: forget the dog and drop late answers.
  void pause() {
    _active = false;
    _letGo?.cancel();
    _presence.reset();
    _aim.reset();
  }

  void resume() {
    _active = true;
    _lastSent = null;
  }

  void dispose() => pause();
}
