import '../images/dog_vision.dart' show LiveDog, kGateMinBboxArea;

/// Where the dog is in the live picture, for somebody who aims by ear.
enum DogAim { none, left, right, high, low, far, good }

/// Which way to turn comes before "move closer": a dog has to be in the
/// picture before its size matters.
DogAim aimOf(LiveDog dog) {
  if (dog.area <= 0) return DogAim.none;
  if (dog.x < 0.3) return DogAim.left;
  if (dog.x > 0.7) return DogAim.right;
  if (dog.y < 0.2) return DogAim.high;
  if (dog.y > 0.8) return DogAim.low;
  return dog.area < kGateMinBboxArea ? DogAim.far : DogAim.good;
}

/// Turns the aim of every frame into something worth saying: a dog moves and
/// Vision misses a frame now and then, and a voice that says all of it is no
/// use. A new aim is said once it has held for [settle], and never sooner
/// than [gap] after the last one.
///
/// Pure and clock-free, like DogPresence: callers pass the frame time.
class AimVoice {
  static const settle = Duration(milliseconds: 500);
  static const gap = Duration(milliseconds: 1800);

  DogAim _said = DogAim.none;
  DogAim _now = DogAim.none;
  Duration _since = Duration.zero;
  Duration? _lastSaid;
  Duration? _lastDog;

  /// What was said last.
  DogAim get said => _said;

  /// One frame's [aim] at time [at]. Returns true when there is something new
  /// to say.
  bool frame(DogAim aim, {required Duration at}) {
    if (aim != DogAim.none) _lastDog = at;
    final dog = _lastDog;
    // Vision missed the dog for a frame or two: still where it was.
    final missed = aim == DogAim.none && dog != null && at - dog < settle;
    if (!missed && aim != _now) {
      _now = aim;
      _since = at;
    }
    final last = _lastSaid;
    if (_now == _said ||
        at - _since < settle ||
        (last != null && at - last < gap)) {
      return false;
    }
    _said = _now;
    _lastSaid = at;
    return true;
  }

  /// The camera stopped: nothing in the picture, nothing said.
  void reset() {
    _said = _now = DogAim.none;
    _since = Duration.zero;
    _lastSaid = _lastDog = null;
  }
}
