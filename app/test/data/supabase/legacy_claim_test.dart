import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/push/push_repository.dart';
import 'package:pawid/data/supabase/legacy_claim.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/auth/presentation/sign_in_screen.dart';
import 'package:pawid/features/notifications/application/push_service.dart';
import 'package:pawid/features/scan/application/training_choice.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeSession implements ClaimSession {
  FakeSession({this.signedIn = false});

  @override
  bool signedIn;

  @override
  String? get uid => signedIn ? account : null;
  String account = 'new-uid';
  int refreshes = 0;
  int signOuts = 0;

  @override
  Future<String?> accessToken() async => signedIn ? 'supabase-token' : null;

  @override
  Future<void> refresh() async => refreshes++;

  @override
  Future<void> signOut() async {
    signOuts++;
    signedIn = false;
  }
}

class MemoryStore implements ClaimStore {
  bool done = false;

  @override
  Future<bool> isDone() async => done;

  @override
  Future<void> markDone() async => done = true;
}

/// A phone that can't keep anything more.
class _FullPhone implements SharedPreferences {
  @override
  bool? getBool(String key) => key == 'trainingOk.old-uid' ? false : null;

  @override
  Future<bool> setBool(String key, bool value) async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A phone that lets Snoutbook notify.
class _AllowedPhone implements PushRepository, PushPrefsWriter {
  @override
  Future<bool> allowed() async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

const guest = LegacyAccount(uid: 'old-guest', anonymous: true, providers: [], idToken: _token);
const apple = LegacyAccount(uid: 'old-uid', anonymous: false, providers: ['apple.com'], idToken: _token);

Future<String?> _token() async => 'firebase-token';

void main() {
  late FakeSession session;
  late MemoryStore store;
  late List<http.Request> calls;

  LegacyClaim claim(LegacyAccount? old,
          {int status = 200,
          Object? body,
          void Function()? meanwhile,
          Future<SharedPreferences> Function() prefs =
              SharedPreferences.getInstance}) =>
      LegacyClaim(
        prefs: prefs,
        readLegacy: () async => old,
        session: session,
        aiBaseUrl: 'https://ai.test',
        store: store,
        client: MockClient((req) async {
          calls.add(req);
          meanwhile?.call();
          return http.Response(jsonEncode(body ?? {'claimed': 7}), status);
        }),
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    session = FakeSession();
    store = MemoryStore();
    calls = [];
  });

  test('an account is claimed once', () async {
    session.signedIn = true;
    final c = claim(apple);
    final r = await c.run();
    expect(r.outcome, ClaimOutcome.claimed);
    expect(r.moved, 7);
    expect(session.refreshes, 1);
    expect(store.done, isTrue);
    expect(calls.single.url.toString(), 'https://ai.test/v1/migrate/claim');
    expect(calls.single.headers['Authorization'], 'Bearer supabase-token');
    expect(jsonDecode(calls.single.body), {'firebaseIdToken': 'firebase-token'});
    expect(c.last.value, r);

    expect((await c.run()).outcome, ClaimOutcome.nothing);
    expect(calls, hasLength(1));
  });

  // Kept on the phone per account, and the account gets a new id (sb49).
  group('what was chosen in the old app', () {
    PushService push() => PushService(_AllowedPhone(), () async => null);

    Map<String, Object> switches(String uid,
            {required bool near, required bool dog}) =>
        {
          'push.$uid.asked': true,
          'push.$uid.nearNew': near,
          'push.$uid.nearSeen': near,
          'push.$uid.dogScanned': dog,
        };

    setUp(() => session.signedIn = true);

    test('a notification switched off stays off', () async {
      SharedPreferences.setMockInitialValues(
          switches('old-uid', near: false, dog: true));
      expect((await claim(apple).run()).outcome, ClaimOutcome.claimed);
      expect(await push().kinds('new-uid'),
          (nearNew: false, nearSeen: false, dogScanned: true));
      expect(await push().asked('new-uid'), isTrue);
    });

    // General, 26 December: comments and the weekly recap are new kinds.
    test('comments and the weekly recap start as off for somebody who had '
        'turned everything off', () async {
      SharedPreferences.setMockInitialValues(
          switches('old-uid', near: false, dog: false));
      await claim(apple).run();
      expect(await push().extraKinds('new-uid'),
          (comments: false, weekly: false));
    });

    test('they start as on for everybody else', () async {
      for (final before in [
        switches('old-uid', near: false, dog: true),
        switches('old-uid', near: true, dog: false),
        <String, Object>{},
      ]) {
        SharedPreferences.setMockInitialValues(before);
        store.done = false;
        await claim(apple).run();
        expect(await push().extraKinds('new-uid'),
            (comments: true, weekly: true), reason: '$before');
      }
    });

    test('switches set with the new account stay as they are', () async {
      SharedPreferences.setMockInitialValues({
        ...switches('old-uid', near: false, dog: false),
        ...switches('new-uid', near: true, dog: false),
      });
      await claim(apple).run();
      expect(await push().kinds('new-uid'),
          (nearNew: true, nearSeen: true, dogScanned: false));
      expect(
          await push().extraKinds('new-uid'), (comments: true, weekly: true));
    });

    test('comments switched on with the new account stay on', () async {
      SharedPreferences.setMockInitialValues({
        ...switches('old-uid', near: false, dog: false),
        'push.new-uid.comments': true,
      });
      await claim(apple).run();
      expect((await push().extraKinds('new-uid')).comments, isTrue);
    });

    // Its switch is gone from Settings (#216), the answer isn't.
    test('photos that may not teach Snoutbook still may not', () async {
      SharedPreferences.setMockInitialValues({'trainingOk.old-uid': false});
      await claim(apple).run();
      final container = ProviderContainer(overrides: [
        currentUserProvider.overrideWithValue(
            const AppUser(uid: 'new-uid', displayName: 'Asha')),
      ]);
      addTearDown(container.dispose);
      container.listen(trainingChoiceProvider, (_, _) {});
      await pumpEventQueue();
      // Not null, which is "not known yet".
      expect(container.read(trainingChoiceProvider), isFalse);
      expect(container.read(trainingChoiceProvider.notifier).allows('new-uid'),
          isFalse);
    });

    test('a yes to teaching given with the new account stays', () async {
      SharedPreferences.setMockInitialValues({
        'trainingOk.old-uid': false,
        'trainingOk.new-uid': true,
      });
      await claim(apple).run();
      final p = await SharedPreferences.getInstance();
      expect(p.getBool(trainingChoiceKey('new-uid')), isTrue);
    });

    test('somebody who signs in while the account moves gets none of it',
        () async {
      SharedPreferences.setMockInitialValues({'trainingOk.old-uid': false});
      await claim(apple, meanwhile: () => session.account = 'next-uid').run();
      final p = await SharedPreferences.getInstance();
      expect(p.getBool(trainingChoiceKey('new-uid')), isFalse);
      expect(p.getBool(trainingChoiceKey('next-uid')), isNull);
    });

    test('what could not be kept on the phone is copied at the next start',
        () async {
      SharedPreferences.setMockInitialValues({'trainingOk.old-uid': false});
      final first = await claim(apple, prefs: () async => _FullPhone()).run();
      expect(first.outcome, ClaimOutcome.claimed);
      expect(store.done, isFalse, reason: 'nobody would look again');

      await claim(apple, body: {'claimed': 0}).run();
      expect(store.done, isTrue);
      final p = await SharedPreferences.getInstance();
      expect(p.getBool(trainingChoiceKey('new-uid')), isFalse);
    });

    test('nothing goes to somebody the old account doesn’t belong to',
        () async {
      SharedPreferences.setMockInitialValues({'trainingOk.old-uid': false});
      await claim(apple, status: 409).run();
      final p = await SharedPreferences.getInstance();
      expect(p.getBool(trainingChoiceKey('new-uid')), isNull);
    });
  });

  test('no Firebase account: nothing to do, and never asked again', () async {
    final r = await claim(null).run();
    expect(r.outcome, ClaimOutcome.nothing);
    expect(store.done, isTrue);
    expect(calls, isEmpty);
  });

  test('an old guest is left signed out, with nothing to claim', () async {
    final r = await claim(guest).run();
    expect(r.outcome, ClaimOutcome.nothing);
    expect(session.signedIn, isFalse);
    expect(store.done, isTrue);
    expect(calls, isEmpty);
  });

  test('an Apple account waits for the person to sign in', () async {
    final c = claim(apple);
    final r = await c.run();
    expect(r.outcome, ClaimOutcome.needsSignIn);
    expect(r.providers, ['apple.com']);
    expect(calls, isEmpty);
    expect(store.done, isFalse);

    session.signedIn = true; // they signed in with Apple
    await c.afterSignIn();
    expect(store.done, isTrue);
    expect(calls, hasLength(1));
  });

  test('409: the sign-in is refused and signed out, and it stays pending', () async {
    session.signedIn = true;
    final c = claim(apple, status: 409, body: {'error': {'code': 'SIGN_IN_INSTEAD'}});
    await expectLater(
      c.afterSignIn(),
      throwsA(isA<AuthFailure>()
          .having((e) => e.kind, 'kind', AuthFailureKind.useEarlierSignIn)
          .having((e) => e.providers, 'providers', ['apple.com'])),
    );
    expect(session.signOuts, 1);
    expect(store.done, isFalse);
  });

  test('a server error or no network is tried again next launch', () async {
    session.signedIn = true;
    expect((await claim(apple, status: 503).run()).outcome, ClaimOutcome.later);
    final offline = LegacyClaim(
      readLegacy: () async => apple,
      session: session,
      aiBaseUrl: 'https://ai.test',
      store: store,
      client: MockClient((_) async => throw http.ClientException('offline')),
    );
    expect((await offline.run()).outcome, ClaimOutcome.later);
    await offline.afterSignIn(); // does not throw
    expect(store.done, isFalse);
  });

  test('a refused old token (401 twice), 404 or a 400: given up, never asked again (M1)',
      () async {
    session.signedIn = true;
    for (final status in [401, 404, 400]) {
      store = MemoryStore();
      calls = [];
      session.refreshes = 0;
      final c = claim(apple, status: status);
      final r = await c.run();
      expect(r.outcome, ClaimOutcome.gaveUp, reason: '$status');
      expect(store.done, isTrue, reason: '$status');
      expect(c.done, isTrue);
      // A 401 is asked once more with a fresh session (it may be this app's).
      expect(calls, hasLength(status == 401 ? 2 : 1), reason: '$status');
      expect(session.refreshes, status == 401 ? 1 : 0);
      expect((await c.run()).outcome, ClaimOutcome.nothing);
    }
  });

  test("a 401 that was this app's session gets through after the refresh", () async {
    session.signedIn = true;
    var n = 0;
    final c = LegacyClaim(
      readLegacy: () async => apple,
      session: session,
      aiBaseUrl: 'https://ai.test',
      store: store,
      client: MockClient((_) async =>
          http.Response(jsonEncode({'claimed': 2}), n++ == 0 ? 401 : 200)),
    );
    expect((await c.run()).outcome, ClaimOutcome.claimed);
    expect(store.done, isTrue);
  });

  test('no old token at all: given up', () async {
    session.signedIn = true;
    final r = await LegacyClaim(
      readLegacy: () async => LegacyAccount(
        uid: 'old-uid',
          anonymous: false, providers: const ['apple.com'], idToken: () async => null),
      session: session,
      aiBaseUrl: 'https://ai.test',
      store: store,
      client: MockClient((_) async => throw StateError('not called')),
    ).run();
    expect(r.outcome, ClaimOutcome.gaveUp);
    expect(store.done, isTrue);
  });

  test('busy or slow (408, 429, 502): tried again, not given up', () async {
    session.signedIn = true;
    for (final status in [408, 429, 502]) {
      expect((await claim(apple, status: status).run()).outcome, ClaimOutcome.later,
          reason: '$status');
    }
    expect(store.done, isFalse);
  });

  test('earlierSignInLabel', () {
    expect(earlierSignInLabel(['apple.com']), 'Apple');
    expect(earlierSignInLabel(['google.com', 'password']), 'Google or your email');
    expect(earlierSignInLabel(['phone']), isNull);
    expect(earlierSignInLabel([]), isNull);
  });

  testWidgets('the sign-in error names the earlier sign-in', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: const Scaffold(
        body: AuthErrorCard(
          error: AuthFailure(AuthFailureKind.useEarlierSignIn, providers: ['google.com']),
        ),
      ),
    ));
    expect(find.textContaining('used Google'), findsOneWidget);
  });
}
