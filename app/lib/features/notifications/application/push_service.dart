import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/location/geohash.dart';
import '../../../data/push/push_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../map/data/map_location.dart';
import '../../scan/application/pick_round.dart' show cellsAround;

/// The three kinds of notification, each its own switch in Settings:
/// a dog added near you, a dog seen near you, and your own dog scanned.
typedef PushKinds = ({bool nearNew, bool nearSeen, bool dogScanned});

const PushKinds kPushOff = (nearNew: false, nearSeen: false, dogScanned: false);
const PushKinds kPushAll = (nearNew: true, nearSeen: true, dogScanned: true);

/// M3 optional notification groups: "Notes and replies" (`comments`) and
/// "Weekly recap and check-ins" (`weekly`). Default on only once OS permission
/// is granted.
typedef PushExtraKinds = ({bool comments, bool weekly});

const PushExtraKinds kPushExtraOff = (comments: false, weekly: false);

extension PushKindsX on PushKinds {
  bool get any => nearNew || nearSeen || dogScanned;
}

/// The geohash-5 cell the phone is in, or null when it may not say.
typedef CellReader = Future<String?> Function();

/// Keeps FCM in step with the person's choices (round 7):
/// - the near kinds are topics, `nearNew_<gh5>` and `nearSeen_<gh5>`, one per
///   cell of the nine around the phone, re-subscribed when the cell changes;
/// - "your dog was scanned" is `pushTokens/{uid}.dogScanned`, beside this
///   install's token, which the service reads.
/// Choices live on the phone, per account. Signing out or turning everything
/// off unsubscribes every topic and deletes the token.
class PushService {
  PushService(this._repo, this._cell);

  final PushRepository? _repo;
  final CellReader _cell;

  /// How long an unchanged token write stays fresh before it's written again,
  /// so a token the service pruned comes back.
  static const _rewriteAfter = Duration(days: 7);

  static String _kindKey(String uid, String kind) => 'push.$uid.$kind';
  static String _askedKey(String uid) => 'push.$uid.asked';
  static String _savedKey(String uid) => 'push.$uid.saved';

  /// Every cell the server may have for this phone.
  static const _topicsKey = 'push.topics';

  /// Those of them it may not have: being written, or the write failed.
  static const _unsureKey = 'push.unsure';

  /// The cells it should have.
  static const _wantedKey = 'push.wanted';
  static const _tokenKey = 'push.token';

  /// How long a screen waits for FCM and Firestore.
  static const _patience = Duration(seconds: 5);

  /// How long one request of a [sync] may take.
  static const _request = Duration(seconds: 20);

  /// Moves on at every sign-out: a [sync] begun before it stops at its next
  /// step instead of writing for an account that is gone (sb31).
  int _epoch = 0;

  /// The newest [sync] asked for, and the last one started. They run one at a
  /// time, each reading the choices afresh: two at once each wrote their own
  /// idea of the cells, and a kind turned off meanwhile stayed on (sb44). An
  /// older one stops after the request it is on.
  int _turn = 0;
  Future<void>? _last;

  /// Cells whose request got through after its time was up.
  final _late = <String>{};

  /// The phone's permission as the last [sync] left everything in step with
  /// it. Null while one runs, and after one that didn't get everything done.
  bool? _settled;

  /// How many requests got through after their time was up. One that does while
  /// a [sync] runs may undo what that sync just did.
  int _lates = 0;

  void _cameLate() {
    _lates++;
    _settled = null;
  }

  /// Whether this phone can use push at all (Firebase is set up).
  bool get available => _repo != null;

  /// Each kind as [uid] set it on this phone. Someone who never chose has
  /// every kind on (R9-5, Vortex: all on by default); an explicit off, a
  /// switch turned off or "Not now" on the opt-in card, is never overwritten.
  Future<PushKinds> kinds(String uid) async {
    final p = await SharedPreferences.getInstance();
    final neverChose = p.getBool(_askedKey(uid)) != true;
    bool on(String kind) => p.getBool(_kindKey(uid, kind)) ?? neverChose;
    return (
      nearNew: on('nearNew'),
      nearSeen: on('nearSeen'),
      dogScanned: on('dogScanned'),
    );
  }

  /// Whether the backend stores the two M3 toggles.
  bool get extras => _repo is PushPrefsWriter;

  /// M3 toggles: default on only once OS notification permission is granted,
  /// and off for somebody who had turned off every kind there was before.
  Future<PushExtraKinds> extraKinds(String uid) async {
    if (!extras) return kPushExtraOff;
    final p = await SharedPreferences.getInstance();
    final savedComments = p.getBool(_kindKey(uid, 'comments'));
    final savedWeekly = p.getBool(_kindKey(uid, 'weekly'));
    final start = (savedComments == null || savedWeekly == null) &&
        (await kinds(uid)).any &&
        await allowed();
    return (
      comments: savedComments ?? start,
      weekly: savedWeekly ?? start,
    );
  }

  /// Saves [next] for M3 toggles and syncs the device row. Prompts OS only
  /// when turning a toggle on while notifications are not yet allowed.
  Future<bool> chooseExtra(String uid, PushExtraKinds next) async {
    final repo = _repo;
    if (repo == null) return false;
    final prev = await extraKinds(uid);
    final turningOn =
        (next.comments && !prev.comments) || (next.weekly && !prev.weekly);
    if (turningOn && !await repo.allowed() && !await repo.requestPermission()) {
      return false;
    }
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kindKey(uid, 'comments'), next.comments);
    await p.setBool(_kindKey(uid, 'weekly'), next.weekly);
    await sync(uid).timeout(_patience, onTimeout: () {});
    return true;
  }

  /// Whether the opt-in card has been answered for [uid] on this phone.
  Future<bool> asked(String uid) async =>
      (await SharedPreferences.getInstance()).getBool(_askedKey(uid)) == true;

  Future<void> markAsked(String uid) async =>
      (await SharedPreferences.getInstance()).setBool(_askedKey(uid), true);

  /// Saves [next] and applies it. The phone is asked for permission only
  /// when a kind is being turned on, or for the opt-in card's `Turn on`
  /// ([optIn]): someone who never chose already has every kind on, and
  /// turning one off must save without a prompt (or after one refused long
  /// ago). False, and nothing saved, when the phone refused.
  Future<bool> choose(String uid, PushKinds next, {bool optIn = false}) async {
    final repo = _repo;
    if (repo == null) return false;
    final prev = await kinds(uid);
    final turningOn = (next.nearNew && !prev.nearNew) ||
        (next.nearSeen && !prev.nearSeen) ||
        (next.dogScanned && !prev.dogScanned);
    if ((turningOn || (optIn && next.any)) &&
        !await repo.allowed() &&
        !await repo.requestPermission()) {
      return false;
    }
    final p = await SharedPreferences.getInstance();
    // The other two start from these three ([extraKinds]), so what they are now
    // is saved first: they don't change along. Off only because the phone
    // doesn't allow notifications yet is not a choice.
    final extra = await extraKinds(uid);
    if (extras && (extra.comments || !prev.any)) {
      await p.setBool(_kindKey(uid, 'comments'), extra.comments);
    }
    if (extras && (extra.weekly || !prev.any)) {
      await p.setBool(_kindKey(uid, 'weekly'), extra.weekly);
    }
    await p.setBool(_kindKey(uid, 'nearNew'), next.nearNew);
    await p.setBool(_kindKey(uid, 'nearSeen'), next.nearSeen);
    await p.setBool(_kindKey(uid, 'dogScanned'), next.dogScanned);
    await p.setBool(_askedKey(uid), true);
    // Offline, a Firestore write only finishes when the server has it: the
    // choice is saved, so don't hold the switch for that.
    await sync(uid).timeout(_patience, onTimeout: () {});
    return true;
  }

  /// Whether the phone lets Snoutbook notify now; false with no push.
  Future<bool> allowed() async => await _repo?.allowed() ?? false;

  /// [uid] is back in the app, maybe from the phone's own settings. Syncs when
  /// notifications were turned on or off there, or the last [sync] isn't done
  /// or left something open. Otherwise it only reads the permission: the phone
  /// isn't located.
  Future<void> returned(String uid) async {
    final repo = _repo;
    if (repo == null) return;
    final epoch = _epoch;
    final on = await repo.allowed();
    if (epoch == _epoch && on != _settled) await sync(uid);
  }

  /// Settings' "Allow notifications". Shows the phone's prompt while it can
  /// still ask: true when allowed after it (and push is brought in step for
  /// [uid]), false when refused. Null when the phone won't ask again: only
  /// its own settings can turn notifications on now.
  Future<bool?> allow(String uid) async {
    final repo = _repo;
    if (repo == null) return false;
    if (!await repo.allowed()) {
      if (!await repo.canAsk()) return null;
      if (!await repo.requestPermission()) return false;
    }
    await sync(uid).timeout(_patience, onTimeout: () {});
    return true;
  }

  /// Makes FCM and `pushTokens/{uid}` match [uid]'s choices and where the
  /// phone is now. Safe to run often: it writes only what changed. Stops,
  /// without retrying, once the person signs out or the server says nobody
  /// is signed in ([PushSignedOut]); the next sign-in syncs again.
  Future<void> sync(String uid) {
    final epoch = _epoch, turn = ++_turn, before = _last;
    _settled = null;
    Future<void> run() async {
      try {
        if (before != null) await before;
      } on Object {
        // Told to whoever asked for that one.
      }
      // A newer one is waiting, and does all this one would.
      if (turn != _turn) return;
      try {
        await _sync(uid, () => epoch == _epoch && turn == _turn);
      } on PushSignedOut {
        // Nothing to do until someone signs in, or a newer one took over.
      }
    }

    return _last = run();
  }

  Future<void> _sync(String uid, bool Function() ok) async {
    final epoch = _epoch, lates = _lates;
    void live() {
      if (!ok()) throw const PushSignedOut();
    }

    final repo = _repo;
    if (repo == null) return;
    final k = await kinds(uid);
    final extra = await extraKinds(uid);
    live();
    final p = await SharedPreferences.getInstance();
    live();
    if (!k.any && !extra.comments && !extra.weekly) {
      await _clear(live, uid: uid);
      return;
    }
    if (!await repo.allowed()) {
      // A clear no from the phone: nothing sent would show, so the server has
      // no use for where the phone is. The choices stay for when it is on
      // again. No answer, or not asked yet, is not a no.
      if (repo is PushRefusal && await (repo as PushRefusal).refused()) {
        await _clear(live, uid: uid, keepWanted: true);
        // With the token still noted, the server's row is still there.
        if (ok() && _lates == lates && p.getString(_tokenKey) == null) {
          _settled = false;
        }
      }
      return;
    }

    // Longer than the repository's own wait, which falls back on the token it
    // had before.
    final token = await _orNull(repo.token(), _request + _patience);
    live();
    // Nothing can be written without it; the next sync finds the difference.
    if (token == null) return;
    final old = p.getString(_tokenKey);
    if (old != null && old != token) {
      // A new token has no cells: they went with the old one's row.
      await p.setStringList(
          _unsureKey, p.getStringList(_topicsKey) ?? const []);
      await _step(live, () => repo.removeToken(uid, old));
    }
    final sig = '$token|${k.dogScanned}|${extra.comments}|${extra.weekly}';
    final saved = p.getString(_savedKey(uid))?.split('@');
    final fresh = saved != null &&
        saved.length == 2 &&
        saved[0] == sig &&
        DateTime.now()
                .difference(DateTime.fromMillisecondsSinceEpoch(
                    int.tryParse(saved[1]) ?? 0))
                .compareTo(_rewriteAfter) <
            0;
    if (!fresh) {
      live();
      // Noted first: a save that gets through late has a row to take away.
      await p.setString(_tokenKey, token);
      live();
      final save = repo is PushPrefsWriter
          ? (repo as PushPrefsWriter).savePrefs(
              uid,
              token,
              dogScanned: k.dogScanned,
              comments: extra.comments,
              weekly: extra.weekly,
            )
          : repo.saveToken(uid, token, dogScanned: k.dogScanned);
      try {
        await save.timeout(_request);
      } on Object catch (e) {
        // It may have reached the server, or still do: what is saved there is
        // unknown, so the next sync sends the choices again.
        await p.remove(_savedKey(uid));
        if (e is TimeoutException) {
          save.then((_) {
            _cameLate();
            return p.remove(_savedKey(uid));
          }).ignore();
        }
        rethrow;
      }
      if (epoch != _epoch) throw const PushSignedOut();
      await p.setString(
          _savedKey(uid), '$sig@${DateTime.now().millisecondsSinceEpoch}');
    }

    final cell = await _orNull(_cell(), _request);
    live();
    final late = {..._late};
    final may = {...?p.getStringList(_topicsKey), ...late};
    final unsure = {...?p.getStringList(_unsureKey), ...late};
    final Set<String> want;
    if (cell == null) {
      // Not knowing where the phone is now isn't a move: keep the cells it
      // should have, minus any kind turned off.
      want = {
        for (final t in p.getStringList(_wantedKey) ?? may)
          if ((k.nearNew && t.startsWith('nearNew_')) ||
              (k.nearSeen && t.startsWith('nearSeen_')))
            t,
      };
    } else {
      want = {
        for (final c in cellsAround(cell)) ...[
          if (k.nearNew) 'nearNew_$c',
          if (k.nearSeen) 'nearSeen_$c',
        ],
      };
    }
    final missing = want.difference(may.difference(unsure));
    // Off first if it may be there: the server refuses a tenth cell of a kind,
    // and counts one it already has.
    final off = {...may.difference(want), ...missing.intersection(may)};
    // All at once: a sign-out in between would clear only some.
    Future<void> note(Set<String> topics, Set<String> unsure) => Future.wait([
          p.setStringList(_topicsKey, topics.toList()..sort()),
          p.setStringList(_unsureKey, unsure.toList()..sort()),
          p.setStringList(_wantedKey, want.toList()..sort()),
        ]);

    // Before the writes, in case the app is closed halfway: a cell this phone
    // has no note of could never be turned off.
    await note({...may, ...want}, {...off, ...missing});
    _late.removeAll(late);
    final open = {...off};
    try {
      for (final t in off) {
        if (await _write(live, t, () => repo.unsubscribe(t))) {
          may.remove(t);
          open.remove(t);
        }
      }
      for (final t in missing) {
        live();
        may.add(t);
        open.add(t);
        if (await _write(live, t, () => repo.subscribe(t))) open.remove(t);
      }
    } finally {
      // Also when a newer sync took over: it waits, and goes on from here.
      if (epoch == _epoch) await note(may, open);
    }
    if (ok() && _lates == lates && open.isEmpty) _settled = true;
  }

  /// Null when [answer] takes longer than [limit]. Not `onTimeout: () => null`:
  /// that throws when the future at hand is one of a non-null type.
  static Future<String?> _orNull(Future<String?> answer, Duration limit) async {
    try {
      return await answer.timeout(limit);
    } on TimeoutException {
      return null;
    }
  }

  /// One cell's request, see [_step].
  Future<bool> _write(
      void Function() live, String t, Future<void> Function() step) {
    final epoch = _epoch;
    return _step(live, step, onLate: () async {
      if (epoch != _epoch) return;
      _cameLate();
      _late.add(t);
      // On disk too: the app may be closed before the next sync.
      final p = await SharedPreferences.getInstance();
      if (epoch != _epoch) return;
      await Future.wait([
        for (final key in [_topicsKey, _unsureKey])
          p.setStringList(key, {...?p.getStringList(key), t}.toList()..sort()),
      ]);
    });
  }

  /// One write of [sync]: false when it failed or took too long, and may be
  /// tried next time ([onLate] runs if it gets through after that); a
  /// [PushSignedOut] (or a sign-out or newer [sync] before it) ends the sync.
  static Future<bool> _step(void Function() live, Future<void> Function() step,
      {void Function()? onLate}) async {
    live();
    final request = step();
    try {
      await request.timeout(_request);
      return true;
    } on PushSignedOut {
      rethrow;
    } on TimeoutException {
      request.then((_) => onLate?.call()).ignore();
      return false;
    } on Object {
      return false;
    }
  }

  /// Before the session goes. Quick on Supabase (nothing waits for the
  /// network); returns the server's part, to run once signed out. The choices
  /// stay, for the next sign-in on this phone.
  Future<Future<void> Function()> signOut(String uid) async {
    _newEpoch();
    Future<void> nothing() async {}
    final repo = _repo;
    if (repo == null) return nothing;
    final p = await SharedPreferences.getInstance();
    final topics = p.getStringList(_topicsKey) ?? const <String>[];
    final token = p.getString(_tokenKey);
    await _forgetCells(p);
    if (topics.isEmpty && token == null) return nothing;
    await p.remove(_savedKey(uid));
    return repo
        .detach(uid, token, topics)
        .timeout(_patience, onTimeout: () => nothing);
  }

  /// After the account's data is gone (its token doc with it).
  Future<void> forget() {
    _newEpoch();
    final epoch = _epoch;
    return _clear(() {
      if (epoch != _epoch) throw const PushSignedOut();
    });
  }

  /// Whoever is next doesn't wait for, or hear of, the syncs before.
  void _newEpoch() {
    _epoch++;
    _last = null;
    _settled = null;
    _late.clear();
  }

  Future<void> _forgetCells(SharedPreferences p, {bool keepWanted = false}) =>
      Future.wait([
        for (final key in [
          _topicsKey,
          if (!keepWanted) _wantedKey,
          _unsureKey,
          _tokenKey,
        ])
          p.remove(key),
      ]);

  /// Unsubscribes every topic, takes the token off [uid]'s doc when given,
  /// and deletes it. The choices stay, for the next sign-in on this phone.
  /// [live] throws once someone else has taken over. [keepWanted] leaves the
  /// cells noted on the phone, for a [sync] that can't locate it later.
  Future<void> _clear(void Function() live,
      {String? uid, bool keepWanted = false}) async {
    final repo = _repo;
    if (repo == null) return;
    final p = await SharedPreferences.getInstance();
    live();
    final topics = p.getStringList(_topicsKey) ?? const <String>[];
    final token = p.getString(_tokenKey);
    if (topics.isEmpty && token == null) {
      return _forgetCells(p, keepWanted: keepWanted);
    }
    await p.setStringList(_unsureKey, topics);
    // A server that says nobody is signed in is no reason to leave the phone
    // registered: only a sign-out or a newer sync stops this.
    Future<bool> server(Future<bool> Function() step) async {
      try {
        return await step();
      } on PushSignedOut {
        live();
        return false;
      }
    }

    for (final t in topics) {
      await server(() => _write(live, t, () => repo.unsubscribe(t)));
    }
    var gone = true;
    if (uid != null && token != null) {
      live();
      // First: cut short after the row went, the next sync must save it again.
      await p.remove(_savedKey(uid));
      final epoch = _epoch;
      gone = await server(() => _step(live, () => repo.removeToken(uid, token),
              onLate: () {
            // It may have taken a newer row with it, cells and all.
            if (epoch != _epoch) return;
            _cameLate();
            _late.addAll(p.getStringList(_topicsKey) ?? const []);
            p.remove(_savedKey(uid)).ignore();
          }));
    }
    await _step(live, repo.deleteToken);
    live();
    // With the row still there, the next sync tries again.
    if (gone) await _forgetCells(p, keepWanted: keepWanted);
  }
}

final pushServiceProvider = Provider<PushService>((ref) {
  return PushService(ref.watch(pushRepositoryProvider), () async {
    final location = ref.read(mapLocationProvider);
    if (await location.access(ask: false) != MapAccess.granted) return null;
    final here = await location.roughPosition();
    if (here == null) return null;
    return encodeGeohash(here.lat, here.lon, precision: 5);
  });
});

final pushKindsProvider =
    FutureProvider.autoDispose.family<PushKinds, String>((ref, uid) {
  return ref.watch(pushServiceProvider).kinds(uid);
});

final pushExtraKindsProvider =
    FutureProvider.autoDispose.family<PushExtraKinds, String>((ref, uid) {
  return ref.watch(pushServiceProvider).extraKinds(uid);
});

/// Whether the phone lets Snoutbook notify. Settings shows "Allow
/// notifications" while this is false.
final pushAllowedProvider = FutureProvider.autoDispose<bool>((ref) {
  return ref.watch(pushServiceProvider).allowed();
});

/// True once the opt-in card is answered, or when push isn't available.
final pushAskedProvider =
    FutureProvider.autoDispose.family<bool, String>((ref, uid) async {
  final push = ref.watch(pushServiceProvider);
  if (!push.available) return true;
  return push.asked(uid);
});

/// Brings push in step for whoever is signed in. Watched by the shell, so it
/// runs when the app opens; invalidated when the phone's position is read
/// again, which is how a new cell gets its topics. Paused while a page covers
/// the shell; coming back to the app is [PushService.returned].
final pushSyncProvider = FutureProvider<void>((ref) async {
  final push = ref.watch(pushServiceProvider);
  if (!push.available) return;
  final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
  if (uid == null) return;
  await push.sync(uid);
});

/// One tapped notification: the dog or route it opens (e.g. `/you` for the
/// Monday pack recap). [n] tells two taps on the same target apart.
typedef PushTap = ({String? dogId, String? route, int n});

/// Each notification tapped, in order. Read through [pendingPushTapProvider],
/// which keeps a tap until the shell is there to open it.
final pushTapProvider = StreamProvider<PushTap>((ref) {
  final repo = ref.watch(pushRepositoryProvider);
  if (repo == null) return const Stream<PushTap>.empty();
  var n = 0;
  return repo.taps().expand((data) => [
        if (data['route'] case final String route when route.startsWith('/'))
          (dogId: null, route: route, n: n++)
        else if (data['dogId'] case final String id when id.isNotEmpty)
          (dogId: id, route: null, n: n++),
      ]);
});

/// The last tapped notification not opened yet. The router keeps this alive
/// from launch and opens it once the person is in the app, so a tap that
/// comes while the sign-in screen or the 18+ question is up waits instead of
/// being lost (L19).
final pendingPushTapProvider =
    NotifierProvider<PendingPushTap, PushTap?>(PendingPushTap.new);

class PendingPushTap extends Notifier<PushTap?> {
  @override
  PushTap? build() {
    ref.listen(pushTapProvider, (_, tap) {
      if (tap case AsyncData(:final value)) state = value;
    });
    // A tap kept for one account is not opened for the next one.
    ref.listen(currentUserProvider.select((u) => u?.uid), (before, now) {
      if (before != null && before != now) state = null;
    });
    return null;
  }

  /// The tap to open now, if any; it is opened once.
  PushTap? take() {
    final tap = state;
    state = null;
    return tap;
  }
}
