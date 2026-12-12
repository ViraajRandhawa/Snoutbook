import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the install remembers that the first-run intro was shown (sb40).
const kIntroSeenKey = 'intro.seen';

/// Whether this install has seen the first-run intro. main() reads the flag
/// before the first frame, so the router can decide without waiting; without
/// that override (tests, the tour) it counts as seen.
class IntroSeen extends Notifier<bool> {
  IntroSeen([this._initial = true]);

  final bool _initial;

  @override
  bool build() => _initial;

  /// Skip or finish: never again on this install. A failed write still ends
  /// it for this run.
  Future<void> done() async {
    state = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kIntroSeenKey, true);
    } on Object {
      return;
    }
  }
}

final introSeenProvider = NotifierProvider<IntroSeen, bool>(IntroSeen.new);

/// The stored flag; a store that can't be read counts as seen, so a broken
/// store never shows the intro at every launch.
Future<bool> readIntroSeen() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(kIntroSeenKey) ?? false;
  } on Object {
    return true;
  }
}
