/// A signed-in user as the app's domain sees it — never a Firebase `User`
/// (Data layer returns domain types, per frontend.md).
class AppUser {
  const AppUser({required this.uid, required this.displayName});

  final String uid;

  /// How this person is named to other people: the name they typed, or the
  /// one Apple or Google gave. Empty when there is none yet; the app then asks
  /// "What should people call you?" (round 8, R12) before they add or pick a
  /// dog. Never made up: the generated names of rounds 1-7 ("Warm Buddy") are
  /// gone, see [realName].
  final String displayName;

  /// [displayName] if it is a real name, else null.
  String? get name => realName(displayName);
}

// The words of the generated names rounds 1-7 gave people with no name
// ("Sunny Neighbour"). Kept only to recognise one still sitting in an old
// profile; `ai-service/app/admin/scoreboard.py` has the same lists.
const _oldAdjectives = {
  'Sunny', 'Cosy', 'Kind', 'Happy', 'Gentle', 'Brave', 'Merry', 'Snug',
  'Warm', 'Cheery', 'Quiet', 'Sleepy', 'Lucky', 'Breezy', 'Toasty', 'Jolly',
};
const _oldNouns = {
  'Neighbour', 'Friend', 'Pal', 'Buddy', 'Walker', 'Sidekick', 'Human',
  'Companion', 'Wanderer', 'Regular', 'Visitor', 'Local',
};
const _standIns = {'someone', 'a neighbour', 'a neighbor'};

/// True for an old generated name ("Warm Buddy") or a stand-in ("Someone"):
/// never shown as a person's name (R12).
bool isGeneratedName(String name) {
  final words = name.trim().split(RegExp(r'\s+'));
  if (words.length == 2 &&
      _oldAdjectives.contains(words[0]) &&
      _oldNouns.contains(words[1])) {
    return true;
  }
  return _standIns.contains(name.trim().toLowerCase());
}

/// [name] with its spaces tidied, or null when it is empty or not a name a
/// person chose. The board's rule, the same as `scoreboard.real_name`.
String? realName(String? name) {
  if (name == null) return null;
  final tidy = name.trim().split(RegExp(r'\s+')).join(' ');
  return tidy.isEmpty || isGeneratedName(tidy) ? null : tidy;
}
