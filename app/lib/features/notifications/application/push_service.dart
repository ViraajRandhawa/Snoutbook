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

  /// Those of them it may not have: the write failed, or was cut short.
  static const _wantedKey = 'push.wanted';
  static const _tokenKey = 'push.token';

  /// How long a screen waits for FCM and Firestore.
  static const _patience = Duration(seconds: 5);

  /// How long a [sync] waits for the one before it.
  static const _stuck = Duration(seconds: 60);

  /// Moves on at every sign-out: a [sync] begun before it stops at its next
  /// step instead of writing for an account that is gone (sb31).
  int _epoch = 0;

  /// The newest [sync] asked for, and the last one started. They run one at a
  /// time, each reading the choices afresh: two at once each wrote their own
  /// idea of the cells, and a kind turned off meanwhile stayed on (sb44).
  int _turn = 0;
  Future<void> _last = Future.value();

  /// The [_turn] that may write. One given up on ([_stuck]) no longer may.
  int _running = 0;

  /// Cells written by a sync after it was given up on.
  final _late = <String>{};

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

  /// M3 toggles: default on only once OS notification permission is granted.
  Future<PushExtraKinds> extraKinds(String uid) async {
    if (!extras) return kPushExtraOff;
    final p = await SharedPreferences.getInstance();
    final savedComments = p.getBool(_kindKey(uid, 'comments'));
    final savedWeekly = p.getBool(_kindKey(uid, 'weekly'));
    final osOk =
        (savedComments == null || savedWeekly == null) && await allowed();
    return (
      comments: savedComments ?? osOk,
      weekly: savedWeekly ?? osOk,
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
    Future<void> run() async {
      try {
        // Bounded: one stuck request must not end syncing for good.
        await before.timeout(_stuck);
      } on Object {
        // Told to whoever asked for that one.
      }
      // A newer one is waiting, and does all this one would.
      if (turn != _turn) return;
      _running = turn;
      try {
        await _sync(uid, () => epoch == _epoch && turn == _running);
      } on PushSignedOut {
        // Nothing to do until someone signs in, unless this one was given up
        // on and got through after all: the newer choices go again.
        if (epoch == _epoch && turn != _running) sync(uid).ignore();
      }
    }

    return _last = run();
  }

  Future<void> _sync(String uid, bool Function() ok) async {
    final epoch = _epoch;
    void live() {
      if (!ok()) throw const PushSignedOut();
    }

    final repo = _repo;
    if (repo == null) return;
    final k = await kinds(uid);
    final extra = await extraKinds(uid);
    live();
    if (!k.any && !extra.comments && !extra.weekly) {
      await _clear(uid: uid);
      return;
    }
    if (!await repo.allowed()) return;
    final p = await SharedPreferences.getInstance();

    final late = {..._late};
    final unsure = {...?p.getStringList(_wantedKey), ...late};
    var may = {...?p.getStringList(_topicsKey), ...unsure};
    var sure = may.difference(unsure);
    var moved = false;
    final token = await repo.token();
    live();
    if (token != null) {
      final old = p.getString(_tokenKey);
      if (old != null && old != token) {
        // A new token has no cells: they went with the old one's row.
        await p.setStringList(_wantedKey, may.toList()..sort());
        sure = {};
        moved = true;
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
        // A pattern, not `is`: the two interfaces are unrelated.
        if (repo case final PushPrefsWriter writer) {
          await writer.savePrefs(
            uid,
            token,
            dogScanned: k.dogScanned,
            comments: extra.comments,
            weekly: extra.weekly,
          );
        } else {
          await repo.saveToken(uid, token, dogScanned: k.dogScanned);
        }
        await p.setString(_tokenKey, token);
        await p.setString(
            _savedKey(uid), '$sig@${DateTime.now().millisecondsSinceEpoch}');
      }
    }

    final cell = await _cell();
    live();
    final Set<String> want;
    if (cell == null) {
      // Not knowing where the phone is now isn't a move: keep the cells it
      // has, minus any kind turned off.
      want = {
        for (final t in may)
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
    final gone = may.difference(want);
    final retried = moved ? const <String>{} : may.difference(sure);
    may = {...may, ...want};
    // Cut short, nobody knows which of these are off already.
    sure = sure.difference(gone);
    // Both at once: a sign-out in between would clear only one.
    Future<void> remember() => Future.wait([
          p.setStringList(_topicsKey, may.toList()..sort()),
          p.setStringList(_wantedKey, may.difference(sure).toList()..sort()),
        ]);

    // One cell's write. Given up on meanwhile, nobody knows which of the two
    // syncs the server heard last: the next one settles that cell.
    Future<bool> write(String t, Future<void> Function() step) async {
      final done = await _step(live, step);
      if (!ok()) {
        if (epoch == _epoch) _late.add(t); // not after a sign-out
        throw const PushSignedOut();
      }
      return done;
    }

    // Before the writes: a sync cut short must not leave cells on the server
    // that this phone has no note of, or their switch can't turn them off.
    await remember();
    _late.removeAll(late);
    try {
      for (final t in gone) {
        if (moved || await write(t, () => repo.unsubscribe(t))) {
          may.remove(t);
        }
      }
      for (final t in want.difference(sure)) {
        // Off first if it may be there: the server refuses a tenth cell of a
        // kind, and counts one it already has.
        if (retried.contains(t)) await write(t, () => repo.unsubscribe(t));
        if (await write(t, () => repo.subscribe(t))) sure.add(t);
      }
    } finally {
      if (ok()) await remember();
    }
  }

  /// One write of [sync]: false when it failed and may be tried next time;
  /// a [PushSignedOut] (or a sign-out since [sync] began) ends the sync.
  static Future<bool> _step(
      void Function() live, Future<void> Function() step) async {
    live();
    try {
      await step();
      return true;
    } on PushSignedOut {
      rethrow;
    } on Object {
      return false;
    }
  }

  /// Before the session goes. Quick on Supabase (nothing waits for the
  /// network); returns the server's part, to run once signed out. The choices
  /// stay, for the next sign-in on this phone.
  Future<Future<void> Function()> signOut(String uid) async {
    _epoch++;
    _late.clear();
    Future<void> nothing() async {}
    final repo = _repo;
    if (repo == null) return nothing;
    final p = await SharedPreferences.getInstance();
    final topics = p.getStringList(_topicsKey) ?? const <String>[];
    final token = p.getString(_tokenKey);
    await p.remove(_wantedKey);
    if (topics.isEmpty && token == null) return nothing;
    await p.remove(_savedKey(uid));
    await p.remove(_topicsKey);
    await p.remove(_tokenKey);
    return repo
        .detach(uid, token, topics)
        .timeout(_patience, onTimeout: () => nothing);
  }

  /// After the account's data is gone (its token doc with it).
  Future<void> forget() {
    _epoch++;
    _late.clear();
    return _clear();
  }

  /// Unsubscribes every topic, takes the token off [uid]'s doc when given,
  /// and deletes it. The choices stay, for the next sign-in on this phone.
  Future<void> _clear({String? uid}) async {
    final repo = _repo;
    if (repo == null) return;
    final p = await SharedPreferences.getInstance();
    final topics = p.getStringList(_topicsKey) ?? const <String>[];
    final token = p.getString(_tokenKey);
    await p.remove(_wantedKey);
    if (topics.isEmpty && token == null) return;
    for (final t in topics) {
      await _try(() => repo.unsubscribe(t));
    }
    if (uid != null && token != null) {
      await _try(() => repo.removeToken(uid, token));
      await p.remove(_savedKey(uid));
    }
    await _try(repo.deleteToken);
    await p.remove(_topicsKey);
    await p.remove(_tokenKey);
  }

  static Future<bool> _try(Future<void> Function() step) async {
    try {
      await step();
      return true;
    } on Object {
      return false;
    }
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
/// again, which is how a new cell gets its topics.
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
