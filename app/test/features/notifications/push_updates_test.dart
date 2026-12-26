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

class _PrefsPush implements PushRepository, PushPrefsWriter {
  bool permission = true;
  bool asked = false;
  int requests = 0;
  final savedPrefs = <(String, String, bool, bool, bool)>[];
  final tapped = StreamController<Map<String, Object?>>.broadcast();

  @override
  Future<bool> allowed() async => asked && permission;

  @override
  Future<bool> canAsk() async => !asked;

  @override
  Future<bool> requestPermission() async {
    requests++;
    asked = true;
    return permission;
  }

  @override
  Future<String?> token() async => 'tok-m3';

  @override
  Future<void> subscribe(String topic) async {}

  @override
  Future<void> unsubscribe(String topic) async {}

  @override
  Future<void> deleteToken() async {}

  @override
  Future<void> saveToken(String uid, String token,
      {required bool dogScanned}) async {}

  @override
  Future<void> savePrefs(
    String uid,
    String token, {
    required bool dogScanned,
    required bool comments,
    required bool weekly,
  }) async {
    savedPrefs.add((uid, token, dogScanned, comments, weekly));
  }

  @override
  Future<void> removeToken(String uid, String token) async {}

  @override
  Future<Future<void> Function()> detach(
          String uid, String? token, List<String> topics) async =>
      () async {};

  @override
  Stream<Map<String, Object?>> taps() => tapped.stream;
}

void main() {
  late _PrefsPush fake;
  late PushService push;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    fake = _PrefsPush();
    push = PushService(fake, () async => 'tdr1v');
  });

  test('comments and weekly default on only after OS permission is granted',
      () async {
    expect(await push.extraKinds('u1'), (comments: false, weekly: false));

    fake.asked = true;
    expect(await push.extraKinds('u1'), (comments: true, weekly: true));
  });

  // Build 3331 had only the three older kinds. Its update must not switch
  // new ones on for somebody who wanted none (General, 26 December).
  group('comments and the weekly recap after an update', () {
    Map<String, Object> older({required bool near, required bool dog}) => {
          'push.u1.asked': true,
          'push.u1.nearNew': near,
          'push.u1.nearSeen': near,
          'push.u1.dogScanned': dog,
        };

    setUp(() => fake.asked = true); // the phone allows notifications

    test('start as off for somebody who had turned everything off', () async {
      SharedPreferences.setMockInitialValues(older(near: false, dog: false));
      expect(await push.extraKinds('u1'), (comments: false, weekly: false));
      await push.sync('u1');
      expect(fake.savedPrefs, isEmpty, reason: 'set up on the server');
    });

    test('start as on for everybody else', () async {
      for (final before in [
        older(near: false, dog: true),
        older(near: true, dog: false),
        <String, Object>{},
      ]) {
        SharedPreferences.setMockInitialValues(before);
        expect(await push.extraKinds('u1'), (comments: true, weekly: true),
            reason: '$before');
      }
    });

    test('stay on when switched on by hand', () async {
      SharedPreferences.setMockInitialValues({
        ...older(near: false, dog: false),
        'push.u1.comments': true,
      });
      expect((await push.extraKinds('u1')).comments, isTrue);
    });

    test('stay off when one of the others is turned on again', () async {
      SharedPreferences.setMockInitialValues(older(near: false, dog: false));
      const dog = (nearNew: false, nearSeen: false, dogScanned: true);
      expect(await push.choose('u1', dog), isTrue);
      expect(await push.kinds('u1'), dog);
      expect(await push.extraKinds('u1'), (comments: false, weekly: false));
    });

    test('stay on when the three others are turned off in this app', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await push.choose('u1', kPushOff), isTrue);
      expect(await push.kinds('u1'), kPushOff);
      expect(await push.extraKinds('u1'), (comments: true, weekly: true));
    });
  });

  test('chooseExtra prompts OS once when turning on and syncs prefs', () async {
    expect(
      await push.chooseExtra('u1', (comments: true, weekly: false)),
      isTrue,
    );
    expect(fake.requests, 1);
    expect(await push.extraKinds('u1'), (comments: true, weekly: false));
    expect(fake.savedPrefs.last, ('u1', 'tok-m3', true, true, false));
  });

  testWidgets('Settings shows Notes and replies and Weekly recap toggles',
      (tester) async {
    fake.asked = true;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        pushRepositoryProvider.overrideWithValue(fake),
        pushServiceProvider.overrideWithValue(push),
        currentUserProvider.overrideWithValue(
          const AppUser(uid: 'u1', displayName: 'Asha'),
        ),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: PushSettingsSection()),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Notes and replies'), findsOneWidget);
    expect(find.text('Weekly recap and check-ins'), findsOneWidget);
    expect(
      tester.widget<PencilSwitch>(find.byKey(const Key('push-comments'))).value,
      isTrue,
    );
    expect(
      tester.widget<PencilSwitch>(find.byKey(const Key('push-weekly'))).value,
      isTrue,
    );

    await tester.tap(find.byKey(const Key('push-comments')));
    await tester.pumpAndSettle();
    expect(await push.extraKinds('u1'), (comments: false, weekly: true));
    expect(
      tester.widget<PencilSwitch>(find.byKey(const Key('push-comments'))).value,
      isFalse,
    );
    expect(fake.savedPrefs.last, ('u1', 'tok-m3', true, false, true));
  });

  test('pushTapProvider emits route for recap and dogId for dog alerts',
      () async {
    final container = ProviderContainer(overrides: [
      pushRepositoryProvider.overrideWithValue(fake),
      currentUserProvider.overrideWithValue(
        const AppUser(uid: 'u1', displayName: 'Asha'),
      ),
    ]);
    addTearDown(container.dispose);
    container.listen(pendingPushTapProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);

    fake.tapped.add({'type': 'weeklyRecap', 'route': '/you'});
    await Future<void>.delayed(Duration.zero);
    final recap = container.read(pendingPushTapProvider.notifier).take();
    expect(recap?.route, '/you');
    expect(recap?.dogId, isNull);

    fake.tapped.add({'type': 'dogNote', 'dogId': 'd-kalu'});
    await Future<void>.delayed(Duration.zero);
    final note = container.read(pendingPushTapProvider.notifier).take();
    expect(note?.dogId, 'd-kalu');
    expect(note?.route, isNull);
  });
}
