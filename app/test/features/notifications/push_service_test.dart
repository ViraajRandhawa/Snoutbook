import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/push/push_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/notifications/application/push_service.dart';
import 'package:pawid/features/notifications/presentation/push_settings.dart';
import 'package:pawid/features/scan/application/pick_round.dart'
    show cellsAround;

class _Push implements PushRepository {
  bool permission = true;
  bool asked = false;
  String? tok = 'tok-1';
  final topics = <String>{};
  final saved = <(String, String, bool)>[];
  final removed = <(String, String)>[];
  int deletes = 0;

  @override
  Future<bool> allowed() async => asked && permission;

  @override
  Future<bool> requestPermission() async {
    asked = true;
    return permission;
  }

  @override
  Future<String?> token() async => tok;

  @override
  Future<void> subscribe(String topic) async => topics.add(topic);

  @override
  Future<void> unsubscribe(String topic) async => topics.remove(topic);

  @override
  Future<void> deleteToken() async => deletes++;

  @override
  Future<void> saveToken(String uid, String token,
          {required bool dogScanned}) async =>
      saved.add((uid, token, dogScanned));

  @override
  Future<void> removeToken(String uid, String token) async =>
      removed.add((uid, token));

  @override
  Stream<Map<String, Object?>> taps() => const Stream.empty();
}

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
    expect(await push.choose('u1', kPushAll), isTrue);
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
    expect(await push.choose('u1', kPushAll), isFalse);
    expect(fake.topics, isEmpty);
    expect(fake.saved, isEmpty);
    expect(await push.kinds('u1'), kPushOff);
  });

  test('a new cell moves the topics; an unchanged sync writes nothing',
      () async {
    await push.choose('u1', kPushAll);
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
    await push.choose('u1', kPushAll);
    await push.choose(
        'u1', (nearNew: true, nearSeen: false, dogScanned: false));
    expect(fake.topics, _topics('nearNew', 'tdr1v'));
    expect(fake.saved.last, ('u1', 'tok-1', false));
  });

  test('all off, or signing out, unsubscribes everything and drops the token',
      () async {
    await push.choose('u1', kPushAll);
    await push.choose('u1', kPushOff);
    expect(fake.topics, isEmpty);
    expect(fake.removed, [('u1', 'tok-1')]);
    expect(fake.deletes, 1);

    await push.choose('u1', kPushAll);
    await push.signOut('u1');
    expect(fake.topics, isEmpty);
    expect(fake.removed, hasLength(2));
    expect(fake.deletes, 2);
    // The choices stay for the next sign-in on this phone.
    expect(await push.kinds('u1'), kPushAll);
  });

  test('a changed token is taken off the doc', () async {
    await push.choose('u1', kPushAll);
    fake.tok = 'tok-2';
    await push.sync('u1');
    expect(fake.removed, [('u1', 'tok-1')]);
    expect(fake.saved.last, ('u1', 'tok-2', true));
  });

  testWidgets('Settings: three switches, each changes only its kind',
      (tester) async {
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
    expect(find.text('Off'), findsNWidgets(3));

    await tester.tap(find.byKey(const Key('push-dogScanned')));
    await tester.pumpAndSettle();
    expect(await push.kinds('u1'),
        (nearNew: false, nearSeen: false, dogScanned: true));
    expect(find.text('On: when someone spots your dog'), findsOneWidget);
    expect(fake.topics, isEmpty);
    expect(fake.saved, [('u1', 'tok-1', true)]);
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
    expect(fake.topics, hasLength(18));
  });
}
