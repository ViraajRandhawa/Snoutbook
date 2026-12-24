import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/format/text_limits.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/auth/auth_repository.dart';
import '../../../data/users/user_repository.dart';
import '../../../core/errors/crash_reporter.dart';

/// Set while the board still has an old name of [uid]'s: the next launch
/// copies it again.
String boardNamePendingKey(String uid) => 'boardNamePending.$uid';

enum NameStatus {
  /// They have a real name, now the same in Auth, `users/{uid}` and (soon)
  /// on the board.
  named,

  /// No real name anywhere: ask "What should people call you?".
  missing,

  /// Their profile couldn't be read (offline): don't ask yet.
  unknown,
}

/// One person's name, kept the same everywhere it shows (round 8, R12).
///
/// The app shows the Auth profile's name; the board shows `users/{uid}`'s,
/// which the service copies onto `scores/{uid}`. Until round 8 `users/{uid}`
/// was written only when it was created, so a name that changed in Auth any
/// other way left the board behind ("nanaki" there, "derek" in the app).
class DisplayNames {
  DisplayNames({
    required this._auth,
    required this._users,
    required this._refreshBoard,
    Future<SharedPreferences> Function()? prefs,
  }) : _prefs = prefs ?? SharedPreferences.getInstance;

  final AuthRepository _auth;
  final UserRepository _users;
  final Future<void> Function() _refreshBoard;
  final Future<SharedPreferences> Function() _prefs;

  /// Saves [name] as [uid]'s name: the Auth profile, `users/{uid}`, then the
  /// board. Throws when either profile write fails; a board copy that fails
  /// is retried at the next launch ([check]). A name the server refuses
  /// ([ReservedNameException]) is taken off the Auth profile again; if that
  /// fails, [check] finds it at the next launch and asks for another.
  Future<void> save(String uid, String name) async {
    final real = realName(name);
    if (real == null) throw ArgumentError.value(name, 'name', 'not a name');
    final clean = clampRunes(real, kMaxNameLength);
    final before = (await _auth.currentUser())?.name;
    await _auth.updateDisplayName(clean);
    try {
      await _users.updateDisplayName(uid, clean);
    } on ReservedNameException {
      if (before != null && before != clean) {
        try {
          await _auth.updateDisplayName(before);
        } on Object catch (e) {
          reportFailure('name: refused name left on Auth', e);
        }
      }
      rethrow;
    }
    await syncBoard(uid, force: true);
  }

  /// The launch check: lines the two profiles up (the Auth name wins when it
  /// is a real one) and finishes a board copy that failed before.
  Future<NameStatus> check(AppUser user) async {
    final uid = user.uid;
    final String? doc;
    try {
      doc = realName(await _users.displayNameOf(uid));
    } on Object catch (e) {
      reportFailure('name check: profile unread', e); // no user id in logs (L3)
      return user.name == null ? NameStatus.unknown : NameStatus.named;
    }
    var auth = user.name;
    final Object repo = _auth; // Object, so the `is` below can promote
    if (auth != null && doc != null && doc != auth && repo is ServerUser) {
      // This phone's copy of the Auth name may be the old one: changed on
      // another phone, it would be put back here (sb44). The server's decides.
      try {
        auth = (await repo.serverUser()).name;
      } on Object {
        return NameStatus.named; // offline: the next launch checks again
      }
      if (auth != null && auth != user.name) {
        // Saved as it is, which brings this phone's own copy up to date.
        try {
          await _auth.updateDisplayName(auth);
        } on Object catch (e) {
          reportFailure('name check: old name left on this phone', e);
        }
      }
    }
    if (auth != null) {
      if (doc != auth) {
        try {
          await _users.updateDisplayName(uid, auth);
          await syncBoard(uid, force: true);
        } on ReservedNameException {
          // An Apple or Google name like "Snoutbook Team": ask for another.
          return NameStatus.missing;
        } on Object catch (e) {
          reportFailure('name check: profile not updated', e);
        }
      } else {
        await syncBoard(uid);
      }
      return NameStatus.named;
    }
    if (doc == null) return NameStatus.missing;
    try {
      await _auth.updateDisplayName(doc);
    } on Object catch (e) {
      reportFailure('name check: auth name not set', e);
    }
    await syncBoard(uid);
    return NameStatus.named;
  }

  /// Has the service copy the name onto the board, and waits for it. Without
  /// [force] only when an earlier copy failed. True when nothing is left.
  Future<bool> syncBoard(String uid, {bool force = false}) async {
    SharedPreferences? prefs;
    try {
      prefs = await _prefs();
    } on Object {
      prefs = null;
    }
    final key = boardNamePendingKey(uid);
    if (!force && prefs?.getBool(key) != true) return true;
    await prefs?.setBool(key, true);
    try {
      await _refreshBoard();
      await prefs?.remove(key);
      return true;
    } on Object catch (e) {
      reportFailure('board name copy failed', e); // retried next launch
      return false;
    }
  }
}

final displayNamesProvider = Provider<DisplayNames>(
  (ref) => DisplayNames(
    auth: ref.watch(authRepositoryProvider),
    users: ref.watch(userRepositoryProvider),
    // Read when used, so a screen that never copies a name needs no client.
    refreshBoard: () => ref.read(aiClientProvider).refreshBoardName(),
  ),
);
