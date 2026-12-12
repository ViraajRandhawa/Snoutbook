import '../images/dog_vision.dart' show kGateMinBboxArea;

/// How long the chip holds its word before it may change again, and how long
/// "Dog in frame" survives frames with no dog (spec 3.1: debounce 300 ms).
const Duration kDogChipDebounce = Duration(milliseconds: 300);

/// The live chip's debounce: "Dog in frame" or "No dog yet", from a stream of
/// frame results that flickers (a head turning, a hand in the way, Vision
/// missing one frame in five).
///
/// - It turns ON at the first frame where a dog covers [kGateMinBboxArea]: the
///   good news is never late.
/// - It turns OFF only after [kDogChipDebounce] with no such frame, so one
///   missed frame doesn't blink it.
/// - Either way it holds a word for at least [kDogChipDebounce], so it never
///   flickers faster than a person can read.
///
/// Pure and clock-free: callers pass the frame time, so tests drive it.
class DogPresence {
  DogPresence({this.debounce = kDogChipDebounce});

  final Duration debounce;

  bool _shown = false;
  Duration? _lastFlip;
  Duration? _lastDog;

  /// What the chip shows now.
  bool get dogInFrame => _shown;

  /// One frame's result: the largest dog box's share of the frame (0 when
  /// none), at time [at] (monotonic, e.g. a Stopwatch). Returns true when the
  /// chip's word changed.
  bool frame({required double dogArea, required Duration at}) {
    final dog = dogArea >= kGateMinBboxArea;
    if (dog) _lastDog = at;
    return _settle(at, wantDog: dog || _recentDog(at));
  }

  /// No frame arrived (the detector is slow or stopped): lets a shown dog go
  /// once it is stale. Call from a timer; returns true when the word changed.
  bool tick(Duration at) => _settle(at, wantDog: _recentDog(at));

  /// Back to "No dog yet" with no history (camera switched off or on).
  void reset() {
    _shown = false;
    _lastFlip = null;
    _lastDog = null;
  }

  bool _recentDog(Duration at) {
    final last = _lastDog;
    return last != null && at - last < debounce;
  }

  bool _settle(Duration at, {required bool wantDog}) {
    if (wantDog == _shown) return false;
    final flip = _lastFlip;
    if (flip != null && at - flip < debounce) return false;
    _shown = wantDog;
    _lastFlip = at;
    return true;
  }
}
