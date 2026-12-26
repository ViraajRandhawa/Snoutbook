import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pawid/core/widgets/pencil_switch.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/push/push_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/notifications/application/push_service.dart';
import 'package:pawid/features/notifications/presentation/push_settings.dart';
import 'package:pawid/features/scan/application/pick_round.dart'
    show cellsAround;

class _Push implements PushRepository, PushRefusal {
  bool permission = true;

  /// The phone gives no answer about its permission.
  bool silent = false;
  bool asked = false;
  String? tok = 'tok-1';
  final topics = <String>{};
  final saved = <(String, String, bool)>[];
  final removed = <(String, String)>[];
  int deletes = 0;
  int requests = 0;

  @override
  Future<bool> allowed() async => !silent && asked && permission;

  @override
  Future<bool> refused() async => !silent && asked && !permission;

  @override
  Future<bool> canAsk() async => !asked;

  @override
  Future<bool> requestPermission() async {
    requests++;
    asked = true;
    return permission;
  }

  /// When set, [token] waits for it (a sync caught mid-way).
  Completer<void>? tokenGate;

  /// Subscribes tried, failed ones too; [refuse] makes each one fail.
  int subscribeCalls = 0;

  /// A topic here is only subscribed once its gate opens.
  final subscribeGates = <String, Completer<void>>{};
  final unsubscribeGates = <String, Completer<void>>{};

  /// Every unsubscribe and [removeToken] fails with this.
  Object? refuseOff;

  /// The next [removeToken] waits for it.
  Completer<void>? removeGate;
  Object? refuse;

  @override
  Future<String?> token() async {
    await tokenGate?.future;
    return tok;
  }

  @override
  Future<void> subscribe(String topic) async {
    subscribeCalls++;
    if (refuse case final e?) throw e;
    await subscribeGates.remove(topic)?.future;
    topics.add(topic);
  }

  @override
  Future<void> unsubscribe(String topic) async {
    if (refuseOff case final e?) throw e;
    await unsubscribeGates.remove(topic)?.future;
    topics.remove(topic);
  }

  @override
  Future<void> deleteToken() async => deletes++;

  /// The next [saveToken] waits for [saveGate], or fails with [saveError].
  Completer<void>? saveGate;
  Object? saveError;

  @override
  Future<void> saveToken(String uid, String token,
      {required bool dogScanned}) async {
    if (saveError case final e?) throw e;
    await saveGate?.future;
    saved.add((uid, token, dogScanned));
  }

  @override
  Future<void> removeToken(String uid, String token) async {
    if (refuseOff case final e?) throw e;
    final gate = removeGate;
    removeGate = null;
    await gate?.future;
    removed.add((uid, token));
    if (token == tok) topics.clear(); // the row goes, its cells with it
  }

  /// Server-side work [detach] leaves for after the session is gone.
  int serverParts = 0;

  @override
  Future<Future<void> Function()> detach(
      String uid, String? token, List<String> topics) async {
    deletes++;
    return () async {
      serverParts++;
      this.topics.removeAll(topics);
      if (token != null) removed.add((uid, token));
    };
  }

  final tapped = StreamController<Map<String, Object?>>.broadcast();

  @override
  Stream<Map<String, Object?>> taps() => tapped.stream;
}

/// The signed-in person, changeable in a test.
class _Who extends Notifier<AppUser?> {
  @override
  AppUser? build() => const AppUser(uid: 'u1', displayName: 'Asha');

  set who(AppUser? user) => state = user;
}

final _who = NotifierProvider<_Who, AppUser?>(_Who.new);

Set<String> _topics(String kind, String cell) =>
    {for (final c in cellsAround(cell)) '${kind}_$c'};

void main() {
  late _Push fake;
  String? cell;
  late PushService push;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    fake = _Push();
    cell = 'tdr1v';
    push = PushService(fake, () async => cell);
  });

  test('turning all on asks once, saves the token, and listens on 9 cells '
      'for each near kind', () async {
    expect(await push.choose('u1', kPushAll, optIn: true), isTrue);
    expect(fake.asked, isTrue);
    expect(fake.saved, [('u1', 'tok-1', true)]);
    expect(fake.topics, {
      ..._topics('nearNew', 'tdr1v'),
      ..._topics('nearSeen', 'tdr1v'),
    });
    expect(fake.topics, hasLength(18));
    expect(await push.kinds('u1'), kPushAll);
    expect(await push.asked('u1'), isTrue);
  });

  test('a refused permission saves nothing and subscribes nothing', () async {
    fake.permission = false;
    expect(await push.choose('u1', kPushAll, optIn: true), isFalse);
    expect(fake.topics, isEmpty);
    expect(fake.saved, isEmpty);
    // Nothing saved: still never chose, so still the default.
    expect(await push.kinds('u1'), kPushAll);
  });

  test('turning one kind off never asks the phone, even after a refusal',
      () async {
    // Never chose (all on), and the phone refused push long ago.
    fake.permission = false;
    fake.asked = true;
    const next = (nearNew: false, nearSeen: true, dogScanned: true);
    expect(await push.choose('u1', next), isTrue);
    expect(await push.kinds('u1'), next);
    expect(fake.requests, 0);
    expect(fake.topics, isEmpty);
    expect(fake.saved, isEmpty);
    // Turning it back on does ask, and a refusal leaves it off.
    expect(await push.choose('u1', kPushAll), isFalse);
    expect(fake.requests, 1);
    expect(await push.kinds('u1'), next);
  });

  // R9-5: every kind on by default, for new accounts and for anyone who never
  // chose; an explicit off stays off.
  test('someone who never chose has every kind on', () async {
    expect(await push.kinds('u1'), kPushAll);
    expect(await push.kinds('someone-else'), kPushAll);
  });

  test('an explicit off is never overwritten', () async {
    await push.choose(
        'u1', (nearNew: false, nearSeen: true, dogScanned: true));
    expect(await push.kinds('u1'),
        (nearNew: false, nearSeen: true, dogScanned: true));
    await push.choose('u1', kPushOff);
    expect(await push.kinds('u1'), kPushOff);
    // Another account on the same phone still starts with everything on.
    expect(await push.kinds('u2'), kPushAll);
  });

  test('"Not now" on the opt-in card counts as a choice: everything off',
      () async {
    await push.markAsked('u1');
    expect(await push.kinds('u1'), kPushOff);
  });

  test('a phone that never allowed push gets no topics from the default',
      () async {
    await push.sync('u1');
    expect(fake.topics, isEmpty);
    expect(fake.saved, isEmpty);
  });

  test('a new cell moves the topics; an unchanged sync writes nothing',
      () async {
    await push.choose('u1', kPushAll, optIn: true);
    await push.sync('u1');
    expect(fake.saved, hasLength(1));

    cell = 'tdr4k';
    await push.sync('u1');
    expect(fake.topics, {
      ..._topics('nearNew', 'tdr4k'),
      ..._topics('nearSeen', 'tdr4k'),
    });

    // Not knowing where the phone is keeps what it has.
    cell = null;
    await push.sync('u1');
    expect(fake.topics, hasLength(18));
    expect(fake.saved, hasLength(1));
  });

  test('one kind off drops only its topics; dogScanned goes to the doc',
      () async {
    await push.choose('u1', kPushAll, optIn: true);
    await push.choose(
        'u1', (nearNew: true, nearSeen: false, dogScanned: false));
    expect(fake.topics, _topics('nearNew', 'tdr1v'));
    expect(fake.saved.last, ('u1', 'tok-1', false));
  });

  test('all off, or signing out, unsubscribes everything and drops the token',
      () async {
    await push.choose('u1', kPushAll, optIn: true);
    await push.choose('u1', kPushOff);
    expect(fake.topics, isEmpty);
    expect(fake.removed, [('u1', 'tok-1')]);
    expect(fake.deletes, 1);

    await push.choose('u1', kPushAll, optIn: true);
    final serverPart = await push.signOut('u1');
    // The phone is off at once; the server hears when it is asked to.
    expect(fake.removed, hasLength(1));
    await serverPart();
    expect(fake.topics, isEmpty);
    expect(fake.removed, hasLength(2));
    expect(fake.deletes, 2);
    // The choices stay for the next sign-in on this phone.
    expect(await push.kinds('u1'), kPushAll);
  });

  test('signing out mid-sync stops it: nothing more is written (sb31)',
      () async {
    await push.choose('u1', kPushAll, optIn: true);
    final before = fake.subscribeCalls;
    cell = 'tdr1u'; // a move: nine new cells to write
    fake.tokenGate = Completer<void>();
    final running = push.sync('u1');
    await push.signOut('u1');
    fake.tokenGate!.complete();
    await running;
    expect(fake.subscribeCalls, before);
  });

  test('turned off in the phone\'s own settings: the areas go from the server, '
      'once, and are back when it is on again (sb50)', () async {
    await push.choose('u1', kPushAll, optIn: true);
    expect(fake.topics, hasLength(18));

    fake.permission = false;
    await push.sync('u1');
    expect(fake.topics, isEmpty);
    expect(fake.removed, [('u1', 'tok-1')]);
    await push.sync('u1');
    expect(fake.removed, hasLength(1));
    expect(fake.deletes, 1);
    // The switches in Snoutbook stay as they were.
    expect(await push.kinds('u1'), kPushAll);

    fake.permission = true;
    await push.sync('u1');
    expect(fake.topics, hasLength(18));
    expect(fake.saved, hasLength(2));
  });

  test('no answer from the phone, or not asked yet, takes no area away (sb50)',
      () async {
    await push.choose('u1', kPushAll, optIn: true);
    fake.silent = true;
    await push.sync('u1');
    expect(fake.topics, hasLength(18));
    fake
      ..silent = false
      ..asked = false;
    await push.sync('u1');
    expect(fake.topics, hasLength(18));
    expect(fake.removed, isEmpty);
    expect(fake.deletes, 0);
  });

  test('turned off in the phone\'s settings while the server refuses: the next '
      'sync takes the areas away (sb50)', () async {
    await push.choose('u1', kPushAll, optIn: true);
    fake
      ..permission = false
      ..refuseOff = StateError('offline');
    await push.sync('u1');
    expect(fake.removed, isEmpty);
    fake.refuseOff = null;
    await push.sync('u1');
    expect(fake.topics, isEmpty);
    expect(fake.removed, [('u1', 'tok-1')]);
  });

  test('off and on in the phone\'s settings while the phone can\'t be located: '
      'the areas it had are back (sb50)', () async {
    await push.choose('u1', kPushAll, optIn: true);
    final had = {...fake.topics};
    cell = null; // location is off by now
    fake.permission = false;
    await push.sync('u1');
    await push.sync('u1');
    expect(fake.topics, isEmpty);
    fake.permission = true;
    await push.sync('u1');
    expect(fake.topics, had);
  });

  test('on again in the phone\'s settings while the areas are still being taken '
      'away: all of them are back (sb50)', () async {
    await push.choose('u1', kPushAll, optIn: true);
    final gate = Completer<void>();
    fake.unsubscribeGates[fake.topics.first] = gate;
    fake.permission = false;
    final off = push.returned('u1');
    await pumpEventQueue();
    fake.permission = true;
    final on = push.returned('u1');
    await pumpEventQueue();
    gate.complete();
    await Future.wait([off, on]);
    expect(fake.topics, hasLength(18));
  });

  test('off again in the phone\'s settings while it is still registering: no '
      'area is left (sb50)', () async {
    final gate = Completer<void>();
    fake
      ..asked = true
      ..tokenGate = gate;
    final on = push.returned('u1');
    await pumpEventQueue();
    fake.permission = false;
    final off = push.returned('u1');
    await pumpEventQueue();
    gate.complete();
    await Future.wait([on, off]);
    expect(fake.topics, isEmpty);
    expect(fake.saved, isEmpty);
  });

  test('on again, but the areas don\'t get through: the next return to the app '
      'sends them (sb50)', () async {
    await push.choose('u1', kPushAll, optIn: true);
    fake.permission = false;
    await push.returned('u1');
    fake
      ..permission = true
      ..refuse = StateError('flaky');
    await push.returned('u1');
    expect(fake.topics, isEmpty);
    fake.refuse = null;
    await push.returned('u1');
    expect(fake.topics, hasLength(18));
  });

  testWidgets('a removal that gets through while the phone registers again: the '
      'next return to the app repairs it (sb50)', (tester) async {
    Completer<String?>? locating;
    push = PushService(fake, () async => locating?.future);
    fake.asked = true;
    unawaited(push.choose('u1', kPushAll));
    await tester.pump();
    expect(fake.saved, hasLength(1));

    final stuck = Completer<void>();
    fake
      ..removeGate = stuck
      ..permission = false;
    unawaited(push.returned('u1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 21)); // given up on
    fake.permission = true;
    locating = Completer<String?>();
    unawaited(push.returned('u1'));
    await tester.pump();
    expect(fake.saved, hasLength(2));
    stuck.complete(); // takes the new row with it
    await tester.pump();
    locating.complete(null);
    await tester.pump();

    unawaited(push.returned('u1'));
    await tester.pump();
    expect(fake.saved, hasLength(3));
  });

  test('"nobody is signed in" from the server ends the sync, no retry (sb31)',
      () async {
    fake.refuse = const PushSignedOut();
    await push.choose('u1', kPushAll, optIn: true);
    expect(fake.subscribeCalls, 1);
    expect(fake.topics, isEmpty);
    // Any other failure is per topic and tried again on the next sync.
    fake.refuse = StateError('flaky');
    await push.sync('u1');
    expect(fake.subscribeCalls, 1 + 18);
  });

  test('a changed token is taken off the doc', () async {
    await push.choose('u1', kPushAll, optIn: true);
    fake.tok = 'tok-2';
    await push.sync('u1');
    expect(fake.removed, [('u1', 'tok-1')]);
    expect(fake.saved.last, ('u1', 'tok-2', true));
  });

  test('a changed token gets the cells too, not only the row (sb44)', () async {
    await push.choose('u1', kPushAll, optIn: true);
    // iOS gave the phone a new token; the old row went, its cells with it.
    fake
      ..tok = 'tok-2'
      ..topics.clear();
    cell = null; // and the phone doesn't know where it is just now
    await push.sync('u1');
    expect(fake.topics, {
      ..._topics('nearNew', 'tdr1v'),
      ..._topics('nearSeen', 'tdr1v'),
    });
  });

  test('a kind turned off during another sync stays off (sb44)', () async {
    // The app opens and starts to sync; reading the place takes a while.
    final place = Completer<String?>();
    var reads = 0;
    push = PushService(
        fake, () => reads++ == 0 ? place.future : Future.value('tdr1v'));
    fake.asked = true;
    final opening = push.sync('u1');
    await pumpEventQueue();
    expect(reads, 1);

    final turnedOff = push.choose(
        'u1', (nearNew: false, nearSeen: true, dogScanned: true));
    await pumpEventQueue();
    place.complete('tdr1v');
    await Future.wait([opening, turnedOff]);
    expect(fake.topics, _topics('nearSeen', 'tdr1v'));

    // And what the phone remembers is what the server has.
    await push.choose('u1', kPushOff);
    expect(fake.topics, isEmpty);
  });

  test('a changed token that could not be saved still gets its cells later '
      '(sb44)', () async {
    await push.choose('u1', kPushAll, optIn: true);
    fake
      ..tok = 'tok-2'
      ..topics.clear()
      ..saveError = StateError('offline');
    cell = null;
    await expectLater(push.sync('u1'), throwsStateError);
    // Back online, but every cell is refused once.
    fake
      ..saveError = null
      ..refuse = StateError('offline');
    await push.sync('u1');
    expect(fake.topics, isEmpty);
    fake.refuse = null;
    await push.sync('u1');
    expect(fake.topics, {
      ..._topics('nearNew', 'tdr1v'),
      ..._topics('nearSeen', 'tdr1v'),
    });
  });

  test('a save that failed may have landed: the next one is sent, also back '
      'to the old choices (sb47)', () async {
    await push.choose('u1', kPushAll, optIn: true);
    expect(fake.saved, [('u1', 'tok-1', true)]);
    // The answer is lost on the way back; the server may have the new choices.
    fake.saveError = StateError('no answer');
    await push
        .choose('u1', (nearNew: true, nearSeen: true, dogScanned: false))
        .then((_) {}, onError: (_) {});
    await push.sync('u1').then((_) {}, onError: (_) {});
    fake.saveError = null;
    await push.choose('u1', kPushAll);
    await push.sync('u1');
    expect(fake.saved, [('u1', 'tok-1', true), ('u1', 'tok-1', true)]);
  });

  testWidgets('a sync stuck for over a minute does not undo a switch (sb44)',
      (tester) async {
    push = PushService(fake, () async => cell);
    final stuck = Completer<void>();
    fake
      ..asked = true
      ..saveGate = stuck;
    push.sync('u1').ignore(); // told to nobody that it took too long
    await tester.pump();
    fake.saveGate = null;
    unawaited(push.choose(
        'u1', (nearNew: false, nearSeen: true, dogScanned: false)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 61));
    await tester.pump();
    expect(fake.topics, _topics('nearSeen', 'tdr1v'));

    // The old request gets through after all.
    stuck.complete();
    await tester.pump();
    unawaited(push.sync('u1')); // the app is opened again
    await tester.pump();
    await tester.pump();
    expect(fake.topics, _topics('nearSeen', 'tdr1v'));
    // Its old choices reached the server last, so the new ones went again.
    expect(fake.saved.last, ('u1', 'tok-1', false));
  });

  testWidgets('a sync stuck halfway through its cells leaves none behind '
      '(sb44)', (tester) async {
    push = PushService(fake, () async => cell);
    // The very first sync: the phone has no note of any cell yet.
    final cells = _topics('nearNew', 'tdr1v').toList();
    final stuck = Completer<void>();
    fake
      ..asked = true
      ..subscribeGates[cells.last] = stuck;
    unawaited(push.sync('u1'));
    await tester.pump();
    expect(fake.topics, contains(cells.first));
    unawaited(push.choose(
        'u1', (nearNew: false, nearSeen: true, dogScanned: true)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 61));
    await tester.pump();
    expect(fake.topics, _topics('nearSeen', 'tdr1v'));

    // The stuck one gets through after all.
    stuck.complete();
    await tester.pump();
    unawaited(push.sync('u1')); // the app is opened again
    await tester.pump();
    await tester.pump();
    expect(fake.topics, _topics('nearSeen', 'tdr1v'));
  });

  testWidgets('a switch turned off and on again, stuck halfway, gets every '
      'cell back (sb44)', (tester) async {
    push = PushService(fake, () async => cell);
    fake.asked = true;
    unawaited(push.sync('u1'));
    await tester.pump();
    final all = {
      ..._topics('nearNew', 'tdr1v'),
      ..._topics('nearSeen', 'tdr1v'),
    };
    expect(fake.topics, all);

    final cells = _topics('nearNew', 'tdr1v').toList()..sort();
    final stuck = Completer<void>();
    fake.unsubscribeGates[cells[5]] = stuck;
    unawaited(push.choose(
        'u1', (nearNew: false, nearSeen: true, dogScanned: true)));
    await tester.pump();
    expect(fake.topics, isNot(contains(cells.first)));
    unawaited(push.choose('u1', kPushAll));
    await tester.pump();
    await tester.pump(const Duration(seconds: 61));
    await tester.pump();
    expect(fake.topics, all);

    // The stuck one gets through after all.
    stuck.complete();
    await tester.pump();
    unawaited(push.sync('u1')); // the app is opened again
    await tester.pump();
    await tester.pump();
    expect(fake.topics, all);
  });

  testWidgets('everything off and on again, stuck halfway, gets it all back '
      '(sb44)', (tester) async {
    push = PushService(fake, () async => cell);
    fake.asked = true;
    unawaited(push.sync('u1'));
    await tester.pump();
    final all = {...fake.topics};
    expect(all, hasLength(18));

    final stuck = Completer<void>();
    fake.unsubscribeGates[(all.toList()..sort())[5]] = stuck;
    unawaited(push.choose('u1', kPushOff));
    await tester.pump();
    unawaited(push.choose('u1', kPushAll));
    await tester.pump();
    await tester.pump(const Duration(seconds: 61));
    await tester.pump();
    expect(fake.topics, all);
    stuck.complete();
    await tester.pump();
    unawaited(push.sync('u1')); // the app is opened again
    await tester.pump();
    await tester.pump();
    expect(fake.topics, all);
    expect(fake.saved.last, ('u1', 'tok-1', true));
  });

  test('a move cut short ends in the new place, also without location (sb44)',
      () async {
    await push.choose('u1', kPushAll, optIn: true);
    cell = 'tdr4k';
    fake.subscribeGates['nearSeen_tdr4k'] = Completer<void>();
    unawaited(push.sync('u1'));
    await pumpEventQueue();
    // The app is killed there, and opened again with location off.
    push = PushService(fake, () async => null);
    await push.sync('u1');
    expect(fake.topics, {
      ..._topics('nearNew', 'tdr4k'),
      ..._topics('nearSeen', 'tdr4k'),
    });
  });

  testWidgets('a row deleted late, after everything is on again, comes back '
      '(sb44)', (tester) async {
    push = PushService(fake, () async => cell);
    fake.asked = true;
    unawaited(push.sync('u1'));
    await tester.pump();
    final all = {...fake.topics};
    final stuck = Completer<void>();
    fake.removeGate = stuck;
    unawaited(push.choose('u1', kPushOff));
    await tester.pump();
    unawaited(push.choose('u1', kPushAll));
    await tester.pump();
    await tester.pump(const Duration(seconds: 61));
    await tester.pump();
    expect(fake.topics, all);
    stuck.complete();
    await tester.pump();
    expect(fake.topics, isEmpty);
    final saves = fake.saved.length;
    unawaited(push.sync('u1')); // the app is opened again
    await tester.pump();
    await tester.pump();
    expect(fake.topics, all);
    expect(fake.saved, hasLength(saves + 1));
  });

  testWidgets('a first save that comes through late is still undone by a '
      'sign-out (sb44)', (tester) async {
    push = PushService(fake, () async => cell);
    final stuck = Completer<void>();
    fake
      ..asked = true
      ..saveGate = stuck;
    push.sync('u1').ignore();
    await tester.pump();
    await tester.pump(const Duration(seconds: 21));
    stuck.complete();
    await tester.pump();
    Future<void> Function()? serverPart;
    unawaited(push.signOut('u1').then((part) => serverPart = part));
    await tester.pump();
    await serverPart!();
    expect(fake.deletes, 1);
    expect(fake.removed, [('u1', 'tok-1')]);
  });

  test('everything off while the server refuses: the phone is off at once, '
      'the server at the next sync (sb44)', () async {
    await push.choose('u1', kPushAll, optIn: true);
    fake.refuseOff = const PushSignedOut();
    await push.choose('u1', kPushOff);
    expect(fake.deletes, 1);
    fake.refuseOff = null;
    await push.sync('u1');
    expect(fake.topics, isEmpty);
    expect(fake.removed, [('u1', 'tok-1')]);
  });

  testWidgets('a late request is still put right after the app was closed '
      '(sb44)', (tester) async {
    push = PushService(fake, () async => cell);
    fake.asked = true;
    unawaited(push.sync('u1'));
    await tester.pump();
    final all = {...fake.topics};
    final x = (_topics('nearNew', 'tdr1v').toList()..sort()).first;
    final stuck = Completer<void>();
    fake.unsubscribeGates[x] = stuck;
    unawaited(push.choose(
        'u1', (nearNew: false, nearSeen: true, dogScanned: true)));
    await tester.pump();
    unawaited(push.choose('u1', kPushAll));
    await tester.pump();
    await tester.pump(const Duration(seconds: 61));
    await tester.pump();
    expect(fake.topics, all);
    stuck.complete();
    await tester.pump();
    expect(fake.topics, isNot(contains(x)));

    push = PushService(fake, () async => cell); // closed and opened again
    unawaited(push.sync('u1'));
    await tester.pump();
    await tester.pump();
    expect(fake.topics, all);
  });

  test('no token yet: nothing changes, and the switch goes through later '
      '(sb44)', () async {
    await push.choose('u1', kPushAll, optIn: true);
    fake.tok = null;
    await push.choose(
        'u1', (nearNew: false, nearSeen: true, dogScanned: true));
    expect(fake.topics, hasLength(18));
    fake.tok = 'tok-1';
    await push.sync('u1');
    expect(fake.topics, _topics('nearSeen', 'tdr1v'));
  });

  test('one refused cell is tried again alone, and the row stays (sb44)',
      () async {
    await push.choose('u1', kPushAll, optIn: true);
    fake.refuse = StateError('flaky');
    cell = 'tdr1u'; // next door: some cells are shared
    await push.sync('u1');
    fake.refuse = null;
    await push.sync('u1');
    expect(fake.topics, {
      ..._topics('nearNew', 'tdr1u'),
      ..._topics('nearSeen', 'tdr1u'),
    });
    expect(fake.removed, isEmpty);
    expect(fake.saved, hasLength(1));
  });

  test('the next account does not wait for the last one\'s stuck sync (sb44)',
      () async {
    fake.asked = true;
    fake.tokenGate = Completer<void>();
    unawaited(push.sync('u1'));
    await pumpEventQueue();
    await push.signOut('u1');
    fake.tokenGate = null;
    await push.sync('u2').timeout(const Duration(seconds: 5));
    expect(fake.saved.single.$1, 'u2');
  });

  test('signing out halfway leaves no cell for the next account (sb44)',
      () async {
    fake.asked = true;
    final stuck = Completer<void>();
    fake.subscribeGates['nearNew_tdr1v'] = stuck;
    final running = push.sync('u1');
    await pumpEventQueue();
    await (await push.signOut('u1'))();
    stuck.complete();
    await running;
    fake.topics.clear(); // the first account's row is gone, cells with it

    cell = null; // the next person has location off
    await push.sync('u2');
    expect(fake.topics, isEmpty);
  });

  testWidgets('Settings: three switches, each changes only its kind',
      (tester) async {
    fake.asked = true; // the phone already allows push
    await tester.pumpWidget(ProviderScope(
      overrides: [
        pushRepositoryProvider.overrideWithValue(fake),
        pushServiceProvider.overrideWithValue(push),
        currentUserProvider.overrideWithValue(
            const AppUser(uid: 'u1', displayName: 'Asha')),
      ],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: PushSettingsSection())),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('New dogs near you'), findsOneWidget);
    expect(find.text('Dogs seen near you'), findsOneWidget);
    expect(find.text('Your dog was scanned'), findsOneWidget);
    // Never chose: all three on (R9-5), and no "On: ..." line under them.
    for (final key in ['push-nearNew', 'push-nearSeen', 'push-dogScanned']) {
      expect(tester.widget<PencilSwitch>(find.byKey(Key(key))).value, isTrue);
    }
    expect(find.textContaining('On:'), findsNothing);
    expect(find.text('Off'), findsNothing);
    // Allowed: no Allow button.
    expect(find.byKey(const Key('push-allow')), findsNothing);

    await tester.tap(find.byKey(const Key('push-dogScanned')));
    await tester.pumpAndSettle();
    expect(await push.kinds('u1'),
        (nearNew: true, nearSeen: true, dogScanned: false));
    expect(
        tester.widget<PencilSwitch>(find.byKey(const Key('push-dogScanned'))).value,
        isFalse);
    expect(find.textContaining('On:'), findsNothing);
    expect(find.text('Off'), findsNothing);
    expect(fake.topics, {
      ..._topics('nearNew', 'tdr1v'),
      ..._topics('nearSeen', 'tdr1v'),
    });
    expect(fake.saved, [('u1', 'tok-1', false)]);
  });

  test('a tapped notification waits to be opened once, and not for another account (L19)',
      () async {
    final container = ProviderContainer(overrides: [
      pushRepositoryProvider.overrideWithValue(fake),
      currentUserProvider.overrideWith((ref) => ref.watch(_who)),
    ]);
    addTearDown(container.dispose);
    container.listen(pendingPushTapProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);

    fake.tapped.add({'dogId': 'd1'});
    await Future<void>.delayed(Duration.zero);
    expect(container.read(pendingPushTapProvider)?.dogId, 'd1');
    final pending = container.read(pendingPushTapProvider.notifier);
    expect(pending.take()?.dogId, 'd1');
    expect(pending.take(), isNull);

    fake.tapped.add({'dogId': 'd2'});
    await Future<void>.delayed(Duration.zero);
    container.read(_who.notifier).who = null; // signed out
    await Future<void>.delayed(Duration.zero);
    expect(container.read(pendingPushTapProvider), isNull);
  });

  testWidgets('Settings: turning one on when the phone refuses says where to change it (L18)',
      (tester) async {
    fake.permission = false;
    fake.asked = true;
    await push.choose('u1', (nearNew: false, nearSeen: true, dogScanned: true));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        pushRepositoryProvider.overrideWithValue(fake),
        pushServiceProvider.overrideWithValue(push),
        currentUserProvider.overrideWithValue(
            const AppUser(uid: 'u1', displayName: 'Asha')),
      ],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: PushSettingsSection())),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('push-nearNew')));
    await tester.pumpAndSettle();
    expect(tester.widget<PencilSwitch>(find.byKey(const Key('push-nearNew'))).value,
        isFalse);
    expect(find.text(kPushRefused), findsOneWidget);
    expect(find.widgetWithText(SnackBarAction, 'Settings'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text(kPushRefused), findsNothing, reason: 'it goes by itself');
  });

  testWidgets('Settings: a switch turned off stays off when push is refused',
      (tester) async {
    fake.permission = false;
    fake.asked = true;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        pushRepositoryProvider.overrideWithValue(fake),
        pushServiceProvider.overrideWithValue(push),
        currentUserProvider.overrideWithValue(
            const AppUser(uid: 'u1', displayName: 'Asha')),
      ],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: PushSettingsSection())),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('push-nearNew')));
    await tester.pumpAndSettle();
    expect(tester.widget<PencilSwitch>(find.byKey(const Key('push-nearNew'))).value,
        isFalse);
    expect(await push.kinds('u1'),
        (nearNew: false, nearSeen: true, dogScanned: true));
    expect(fake.requests, 0);
    expect(find.textContaining('phone’s settings'), findsNothing);
    expect(find.byKey(const Key('push-allow')), findsOneWidget);
  });

  Future<void> pumpSettings(WidgetTester tester, {void Function()? onOpen}) =>
      tester.pumpWidget(ProviderScope(
        overrides: [
          pushRepositoryProvider.overrideWithValue(fake),
          pushServiceProvider.overrideWithValue(push),
          currentUserProvider.overrideWithValue(
              const AppUser(uid: 'u1', displayName: 'Asha')),
          openNotificationSettingsProvider
              .overrideWithValue(() async {
            onOpen?.call();
          }),
        ],
        child: const MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(child: PushSettingsSection())),
        ),
      ));

  testWidgets('Settings: Allow notifications shows the prompt, then goes',
      (tester) async {
    var opened = 0;
    await pumpSettings(tester, onOpen: () => opened++);
    await tester.pumpAndSettle();
    final allow = find.byKey(const Key('push-allow'));
    expect(allow, findsOneWidget);
    expect(find.text('Allow notifications'), findsOneWidget);
    // Above the switches, and no line under them.
    expect(tester.getTopLeft(allow).dy,
        lessThan(tester.getTopLeft(find.byKey(const Key('push-nearNew'))).dy));
    expect(find.textContaining('settings'), findsNothing);

    await tester.tap(allow);
    await tester.pumpAndSettle();
    expect(fake.requests, 1);
    expect(opened, 0);
    expect(allow, findsNothing);
    // Never chose, so all on: push is brought in step at once.
    expect(fake.topics, hasLength(18));
    expect(fake.saved, [('u1', 'tok-1', true)]);
  });

  testWidgets('Settings: refused before, Allow opens the phone\'s settings; '
      'allowed there, it goes on return', (tester) async {
    fake
      ..asked = true
      ..permission = false;
    var opened = 0;
    await pumpSettings(tester, onOpen: () => opened++);
    await tester.pumpAndSettle();
    final allow = find.byKey(const Key('push-allow'));
    await tester.tap(allow);
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(fake.requests, 0);
    expect(allow, findsOneWidget);

    // Allowed in the phone's settings, then back in the app.
    fake.permission = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(allow, findsNothing);
  });

  testWidgets('the opt-in card asks once', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        pushRepositoryProvider.overrideWithValue(fake),
        pushServiceProvider.overrideWithValue(push),
        currentUserProvider.overrideWithValue(
            const AppUser(uid: 'u1', displayName: 'Asha')),
      ],
      child: const MaterialApp(home: Scaffold(body: PushOptInCard())),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('push-opt-in')), findsOneWidget);
    await tester.tap(find.byKey(const Key('push-opt-in-yes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('push-opt-in')), findsNothing);
    expect(await push.kinds('u1'), kPushAll);
    // Never chose, so already all on: Turn on still shows the phone's
    // prompt, once, and push starts (review r2).
    expect(fake.requests, 1);
    expect(fake.topics, hasLength(18));
    expect(fake.saved, [('u1', 'tok-1', true)]);
  });

  testWidgets('a new account: "Turn on" on the opt-in card asks the phone and '
      'registers this phone for push (12-16)', (tester) async {
    fake.asked = false; // a fresh install: the phone was never asked
    await tester.pumpWidget(ProviderScope(
      overrides: [
        pushServiceProvider.overrideWithValue(push),
        currentUserProvider.overrideWithValue(
            const AppUser(uid: 'u2', displayName: 'Priya')),
      ],
      child: const MaterialApp(home: Scaffold(body: PushOptInCard())),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('push-opt-in')), findsOneWidget);

    await tester.tap(find.byKey(const Key('push-opt-in-yes')));
    await tester.pumpAndSettle();
    expect(fake.requests, 1);
    expect(fake.saved, [('u2', 'tok-1', true)]);
    expect(find.byKey(const Key('push-opt-in')), findsNothing);
  });
}
