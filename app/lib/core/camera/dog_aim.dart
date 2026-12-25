import '../images/dog_vision.dart' show LiveDog, kGateMinBboxArea;

/// Where the dog is in the live picture, for somebody who aims by ear.
enum DogAim { none, left, right, high, low, far, good }

/// Which way to turn comes before "move closer": a dog has to be in the
/// picture before its size matters.
///
/// [was] is the aim until now. It takes a little more than the line to leave
/// left, right, top, bottom or far away again, so a dog that sits on a line
/// doesn't go back and forth over it.
DogAim aimOf(LiveDog dog, {DogAim was = DogAim.none}) {
  if (dog.area <= 0) return DogAim.none;
  double line(DogAim aim, double at, double stay) => was == aim ? stay : at;
  if (dog.x < line(DogAim.left, 0.3, 0.36)) return DogAim.left;
  if (dog.x > line(DogAim.right, 0.7, 0.64)) return DogAim.right;
  if (dog.y < line(DogAim.high, 0.2, 0.26)) return DogAim.high;
  if (dog.y > line(DogAim.low, 0.8, 0.74)) return DogAim.low;
  return dog.area < line(DogAim.far, kGateMinBboxArea, kGateMinBboxArea * 1.2)
      ? DogAim.far
      : DogAim.good;
}

/// Turns the dog of every frame into something worth saying: a dog moves and
/// Vision misses a frame now and then, and a voice that says all of it is no
/// use. A new aim is said once it has held for [settle], and never sooner
/// than [gap] after the last one. A dog that won't hold still is said to be
/// where it is after [patience], so there is never a dog and no word of it.
///
/// Pure and clock-free, like DogPresence: callers pass the frame time.
class AimVoice {
  static const settle = Duration(milliseconds: 500);
  static const gap = Duration(milliseconds: 1800);
  static const patience = Duration(milliseconds: 1000);

  DogAim _said = DogAim.none;
  DogAim _now = DogAim.none;
  Duration _since = Duration.zero;
  Duration? _lastSaid;
  Duration? _firstDog;
  Duration? _lastDog;

  /// What was said last.
  DogAim get said => _said;

  /// Something was said, or is about to be, that a stopped camera has to take
  /// back: keep calling [tick].
  bool get waiting => _said != DogAim.none || _now != DogAim.none;

  /// One frame's largest [dog] at time [at]. Returns true when there is
  /// something new to say.
  bool frame(LiveDog dog, {required Duration at}) {
    final aim = aimOf(dog, was: _now);
    if (aim == DogAim.none) return tick(at);
    _firstDog ??= at;
    _lastDog = at;
    if (aim != _now) {
      _now = aim;
      _since = at;
    }
    return _speak(at);
  }

  /// No dog in this frame, or no frame at all. For less than [settle] the dog
  /// counts as still where it was.
  bool tick(Duration at) {
    final last = _lastDog;
    if (last != null && at - last >= settle) {
      _now = DogAim.none;
      _firstDog = _lastDog = null;
    }
    // Never a word about a dog this frame didn't have.
    return _now == DogAim.none && _speak(at);
  }

  bool _speak(Duration at) {
    final last = _lastSaid;
    if (_now == _said || (last != null && at - last < gap)) return false;
    final dog = _firstDog;
    final held = _now == DogAim.none || at - _since >= settle;
    final restless =
        _said == DogAim.none && dog != null && at - dog >= patience;
    if (!held && !restless) return false;
    _said = _now;
    _lastSaid = at;
    return true;
  }

  /// The camera stopped: nothing in the picture, nothing said.
  void reset() {
    _said = _now = DogAim.none;
    _since = Duration.zero;
    _lastSaid = _firstDog = _lastDog = null;
  }
}
