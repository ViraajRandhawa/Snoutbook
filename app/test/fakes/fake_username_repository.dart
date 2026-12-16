import 'dart:async';

import 'package:pawid/data/users/username_repository.dart';

/// Usernames in memory (sb39). [offline] makes every call throw; [delay]
/// holds every answer back; [taken] and [reserved] are other people's.
class FakeUsernameRepository implements UsernameRepository {
  FakeUsernameRepository({
    Map<String, String>? names,
    this.taken = const {},
    this.reserved = const {},
    this.setAt,
    this.supported = true,
  }) : names = {...?names};

  /// uid → username.
  final Map<String, String> names;
  final Set<String> taken;
  final Set<String> reserved;
  DateTime? setAt;
  @override
  final bool supported;

  bool offline = false;

  /// The profile has a display name (false: the server stored none).
  bool named = true;
  Duration delay = Duration.zero;

  /// What [claim] answers instead of saving, when set.
  UsernameStatus? claimAnswer;

  final statusAsked = <String>[];
  final claimed = <String>[];
  String me = 'me';

  Future<void> _wait() async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (offline) throw TimeoutException('offline');
  }

  bool _isTaken(String n) =>
      taken.contains(n) || names.entries.any((e) => e.value == n && e.key != me);

  @override
  Future<MyUsername> mine(String uid) async {
    await _wait();
    return MyUsername(names[uid], names[uid] == null ? null : setAt, named: named);
  }

  @override
  Future<UsernameStatus> status(String name) async {
    statusAsked.add(name);
    await _wait();
    if (reserved.contains(name)) return UsernameStatus.reserved;
    if (names[me] == name) return UsernameStatus.yours;
    return _isTaken(name) ? UsernameStatus.taken : UsernameStatus.available;
  }

  @override
  Future<UsernameStatus> claim(String name) async {
    await _wait();
    if (claimAnswer case final a?) return a;
    if (_isTaken(name)) return UsernameStatus.taken;
    claimed.add(name);
    names[me] = name;
    setAt = DateTime.now();
    return UsernameStatus.ok;
  }

  @override
  Future<String?> usernameOf(String uid) async {
    await _wait();
    return names[uid];
  }
}
