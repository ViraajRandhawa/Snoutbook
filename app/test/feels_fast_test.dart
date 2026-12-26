import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/features/my_dogs/application/my_dogs_providers.dart';
import 'package:pawid/core/widgets/busy.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/supabase/legacy_claim.dart';
import 'package:pawid/data/supabase/supabase_push_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'fakes/spoken.dart';

// sb28: nothing waits for the network that needn't, and what does wait shows
// it. The risk in that is a screen that disagrees with the session, so those
// paths are here.

const asha = AppUser(uid: 'asha', displayName: 'Asha');

class _Users implements UserRepository {
  _Users([this.gate]);

  /// When set, the profile write never finishes until it does.
  final Completer<void>? gate;

  @override
  Future<void> ensureProfile(AppUser user) => gate?.future ?? Future.value();

  @override
  Future<String?> displayNameOf(String uid) async => null;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

/// Sign-out clears the phone at once and then waits for the server, as
/// Supabase's does; Google answers when the test says.
class _SlowAuth extends FakeAuthRepository {
  _SlowAuth({super.initialUser});

  final server = Completer<void>();
  final google = Completer<void>();
  int googleCalls = 0;

  @override
  Future<void> signOut() async {
    await super.signOut();
    await server.future;
  }

  @override
  Future<AppUser> signInWithGoogle() async {
    googleCalls++;
    await google.future;
    return super.signInWithGoogle();
  }
}

class _StuckSignOut extends FakeAuthRepository {
  _StuckSignOut() : super(initialUser: asha);

  @override
  Future<void> signOut() async => throw const AuthFailure(AuthFailureKind.unknown);
}

ProviderContainer _container(AuthRepository auth, {UserRepository? users}) {
  final c = ProviderContainer(overrides: [
    authRepositoryProvider.overrideWithValue(auth),
    userRepositoryProvider.overrideWithValue(users ?? _Users()),
  ]);
  addTearDown(c.dispose);
  return c;
}

class _SlowDogs implements DogRepository {
  _SlowDogs(this.listed);

  final Dog listed;
  final read = Completer<Dog?>();

  @override
  Stream<List<Dog>> watchMyDogs(String uid) => Stream.value([listed]);

  @override
  Future<Dog?> getDog(String id) => read.future;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Store implements ClaimStore {
  bool done = false;

  @override
  Future<bool> isDone() async => done;

  @override
  Future<void> markDone() async => done = true;
}

class _Session implements ClaimSession {
  @override
  bool signedIn = false;

  @override
  String? get uid => signedIn ? 'new' : null;

  @override
  Future<String?> accessToken() async => signedIn ? 'token' : null;

  @override
  Future<void> refresh() async {}

  @override
  Future<void> signOut() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sign out', () {
    test('is shown before the server answers', () async {
      final auth = _SlowAuth(initialUser: asha);
      final c = _container(auth);
      await c.read(authControllerProvider.future);

      final leaving = c.read(authControllerProvider.notifier).signOut();
      await pumpEventQueue();
      expect(c.read(authControllerProvider).value, isNull);
      expect(c.read(authControllerProvider).isLoading, isFalse);

      auth.server.complete();
      await leaving;
      expect(c.read(authControllerProvider).value, isNull);
    });

    test('that leaves the session behind is not shown as signed out', () async {
      final c = _container(_StuckSignOut());
      await c.read(authControllerProvider.future);
      await c.read(authControllerProvider.notifier).signOut();
      expect(c.read(authControllerProvider).value?.uid, 'asha');
    });
  });

  group('sign in', () {
    test('does not wait for the profile row', () async {
      final c = _container(FakeAuthRepository(),
          users: _Users(Completer<void>()));
      await c.read(authControllerProvider.future);
      await c.read(authControllerProvider.notifier).signInWithGoogle();
      expect(c.read(authControllerProvider).value?.uid, 'google-uid');
    });

    test('takes one attempt at a time, and stays on the screen', () async {
      final auth = _SlowAuth();
      final c = _container(auth);
      await c.read(authControllerProvider.future);
      final notifier = c.read(authControllerProvider.notifier);

      final first = notifier.signInWithGoogle();
      await notifier.signInWithGoogle();
      expect(auth.googleCalls, 1);
      expect(c.read(signInPendingProvider), SignInMethod.google);
      expect(c.read(authControllerProvider).isLoading, isFalse);

      auth.google.complete();
      await first;
      expect(c.read(signInPendingProvider), isNull);
    });

    test('cancelled, then finished after all: the screen follows the session',
        () async {
      final auth = _SlowAuth();
      final c = _container(auth);
      await c.read(authControllerProvider.future);
      final notifier = c.read(authControllerProvider.notifier);

      final first = notifier.signInWithGoogle();
      notifier.cancelSignIn();
      expect(c.read(signInPendingProvider), isNull);
      expect(c.read(authControllerProvider).value, isNull);

      auth.google.complete();
      await first;
      expect(c.read(authControllerProvider).value?.uid, 'google-uid');
    });

    test('cancelled, then failed: nothing changes', () async {
      final auth = _SlowAuth();
      final c = _container(auth);
      await c.read(authControllerProvider.future);
      final notifier = c.read(authControllerProvider.notifier);

      final first = notifier.signInWithGoogle();
      notifier.cancelSignIn();
      auth.google.completeError(const AuthFailure(AuthFailureKind.network));
      await first;
      expect(c.read(authControllerProvider).hasError, isFalse);
      expect(c.read(authControllerProvider).value, isNull);
    });
  });

  group('AsyncButton', () {
    testWidgets('a working button keeps its name and says so (sb52)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AsyncButton.filled(
              busy: true, onPressed: () async {}, child: const Text('Save')),
        ),
      ));
      await tester.pump();
      expect(announced(tester), ['Save\nIn progress']);
      semantics.dispose();
    });

    testWidgets('spins, takes one tap, and keeps its size', (tester) async {
      final work = Completer<void>();
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: AsyncButton.filled(
              onPressed: () {
                taps++;
                return work.future;
              },
              child: const Text('Save my dog'),
            ),
          ),
        ),
      ));
      final size = tester.getSize(find.byType(FilledButton));
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      await tester.tap(find.byType(FilledButton));
      expect(taps, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.getSize(find.byType(FilledButton)), size);

      work.complete();
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('spins behind no question until the work starts',
        (tester) async {
      final answer = Completer<void>();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AsyncButton.text(
            ownSpinner: false,
            onPressed: () => answer.future,
            child: const Text('Post'),
          ),
        ),
      ));
      await tester.tap(find.text('Post'));
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.widget<TextButton>(find.byType(TextButton)).onPressed, isNull);
      answer.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('says so when the action throws', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AsyncButton.text(
            onPressed: () async => throw StateError('no'),
            child: const Text('Go'),
          ),
        ),
      ));
      await tester.tap(find.text('Go'));
      await tester.pump();
      await tester.pump();
      expect(find.text(kActionFailed), findsOneWidget);
    });

    testWidgets('whileBusy covers the screen and lifts on failure',
        (tester) async {
      final work = Completer<void>();
      late BuildContext context;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (c) {
          context = c;
          return const SizedBox();
        }),
      ));
      Object? caught;
      unawaited(whileBusy(context, () => work.future)
          .catchError((Object e) => caught = e));
      await tester.pump();
      expect(find.byKey(const Key('busy-veil')), findsOneWidget);
      work.completeError(StateError('no'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('busy-veil')), findsNothing);
      expect(caught, isStateError);
    });

    testWidgets('a whileBusy with no answer ends, its page still covered (M24)',
        (tester) async {
      late BuildContext context;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (c) {
          context = c;
          return const SizedBox();
        }),
      ));
      Object? failed;
      bool? answer;
      unawaited(whileBusy(context, () => Completer<int>().future)
          .then<void>((_) {}, onError: (Object e) => failed = e));
      unawaited(whileBusy(context, () => Completer<bool>().future,
              onTimeout: () => false)
          .then((v) => answer = v));
      await tester.pump();
      expect(find.byKey(const Key('busy-veil-slow')), findsNothing);
      final semantics = tester.ensureSemantics();
      await tester.pump(const Duration(milliseconds: 1100));
      expect(announced(tester), contains('Loading'));
      semantics.dispose();
      await tester.pump(kBusyPatience - const Duration(milliseconds: 1100));
      expect(find.byKey(const Key('busy-veil-slow')), findsNWidgets(2));
      expect(find.byKey(const Key('busy-veil')), findsNWidgets(2));
      await tester.pump(kBusyLimit - kBusyPatience);
      expect(failed, isA<TimeoutException>());
      expect(answer, isFalse);
      await tester.pump();
      expect(find.byKey(const Key('busy-veil')), findsNothing);
    });
  });

  testWidgets('a dog page opens on the listed copy, and the read wins',
      (tester) async {
    const listed = Dog(
      id: 'd1',
      name: 'Bruno',
      status: 'active',
      sex: 'male',
      ageBand: 'adult',
      earNotch: 'no',
      collar: 'unsure',
      temperamentTags: [],
      registeredBy: 'asha',
    );
    final repo = _SlowDogs(listed);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        dogRepositoryProvider.overrideWithValue(repo),
        currentUserProvider
            .overrideWithValue(const AppUser(uid: 'asha', displayName: 'Asha')),
      ],
      child: MaterialApp(
        home: Consumer(builder: (context, ref, _) {
          ref.watch(myDogsProvider);
          return Consumer(builder: (context, ref, _) {
            final dog = watchDogForPage(ref, 'd1');
            return Text(dog.isLoading ? 'loading' : dog.value?.name ?? 'gone');
          });
        }),
      ),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('Bruno'), findsOneWidget);
    repo.read.complete(null);
    await tester.pump();
    await tester.pump();
    expect(find.text('gone'), findsOneWidget);
  });

  test('the push row is removed with the old account\'s token, with retries',
      () async {
    final calls = <http.Request>[];
    final repo = SupabasePushRepository(
      sb.SupabaseClient('http://localhost:1', 'anon',
          authOptions: const sb.AuthClientOptions(
              autoRefreshToken: false, authFlowType: sb.AuthFlowType.implicit)),
      url: 'https://db.test',
      anonKey: 'anon',
      retryAfter: Duration.zero,
      client: MockClient((r) async {
        calls.add(r);
        return http.Response('', calls.length < 2 ? 503 : 204);
      }),
    );
    await repo.removeWith('old-token', 'device-1');
    expect(calls, hasLength(2));
    expect(calls.last.method, 'DELETE');
    expect(calls.last.url.toString(),
        'https://db.test/rest/v1/push_devices?token=eq.device-1');
    expect(calls.last.headers['Authorization'], 'Bearer old-token');
  });

  test('two claims at once run one after the other, and claim once', () async {
    final session = _Session();
    final account = Completer<LegacyAccount?>();
    var posts = 0;
    final claim = LegacyClaim(
      readLegacy: () => account.future,
      session: session,
      aiBaseUrl: 'https://ai.test',
      store: _Store(),
      client: MockClient((_) async {
        posts++;
        return http.Response('{"claimed": 1}', 200);
      }),
    );
    final atStart = claim.run(); // signed out: nothing to post yet
    final queued = claim.run();
    account.complete(LegacyAccount(
        uid: 'old',
        anonymous: false,
        providers: const ['apple.com'],
        idToken: () async => 'firebase'));
    expect((await atStart).outcome, ClaimOutcome.needsSignIn);
    await queued;
    expect(posts, 0);
    session.signedIn = true;
    final both = await Future.wait([claim.run(), claim.run()]);
    expect([for (final r in both) r.outcome],
        [ClaimOutcome.claimed, ClaimOutcome.nothing]);
    expect(posts, 1);
  });
}
