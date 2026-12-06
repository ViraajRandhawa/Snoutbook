import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The one-time nudge that shows a dog's photos swipe (round 9, R9-6): the
/// first dog with two or more photos that opens on this install slides its
/// print a little and back. Once per install, on the dog sheet or the full
/// profile, whichever comes first.
class SwipeHint {
  SwipeHint(this._prefs);

  final Future<SharedPreferences> Function() _prefs;

  /// Where the install remembers it was shown.
  static const key = 'dogPhotos.swipeNudgeShown';

  /// Claimed in this run already: a second gallery opening while the first
  /// claim is still reading or writing never nudges too.
  var _claimed = false;

  /// True the first time on this install, false ever after. A store that
  /// can't be read means no nudge: the dots and the count still say it.
  Future<bool> claim() async {
    if (_claimed) return false;
    _claimed = true;
    try {
      final prefs = await _prefs();
      if (prefs.getBool(key) ?? false) return false;
      await prefs.setBool(key, true);
      return true;
    } catch (_) {
      return false;
    }
  }
}

final swipeHintProvider =
    Provider<SwipeHint>((_) => SwipeHint(SharedPreferences.getInstance));
