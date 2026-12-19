import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';

// F002-T6: controller behavior that isn't visible through the screens —
// exercised with fakes only (ADR-0016), no Firebase.

class _NoopUserRepository implements UserRepository {
  @override
  Future<void> ensureProfile(AppUser user) async {}

  @override
  Future<String?> displayNameOf(String uid) async => null;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

class _CancellingAuthRepository extends FakeAuthRepository {
  @override
  Future<AppUser> signInWithGoogle() =>
      throw const AuthFailure(AuthFailureKind.cancelled);

  @override
  Future<AppUser> signInWithApple() =>
      throw const AuthFailure(AuthFailureKind.cancelled);
}

class _BrokenProfileRepository implements UserRepository {
  @override
  Future<void> ensureProfile(AppUser user) =>
      throw Exception('firestore down');

  @override
  Future<String?> displayNameOf(String uid) async => null;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

class _FlakyProfileRepository implements UserRepository {
  int attempts = 0;
  bool fail = true;

  @override
  Future<void> ensureProfile(AppUser user) async {
    attempts++;
    if (fail) throw Exception('network dropped');
  }

  @override
  Future<String?> displayNameOf(String uid) async => null;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

ProviderContainer _container(AuthRepository auth,
    {UserRepository? users, Stream<void>? sessionEnded}) {
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      if (sessionEnded != null)
        sessionEndedProvider.overrideWithValue(sessionEnded),
      userRepositoryProvider.overrideWithValue(users ?? _NoopUserRepository()),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('a session ended by the server signs the person out (H8)', () async {
    final repo = FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Asha'));
    final ended = StreamController<void>.broadcast();
    addTearDown(ended.close);
    final container = _container(repo, sessionEnded: ended.stream);
    expect((await container.read(authControllerProvider.future))?.uid, 'u1');

    // A stale event while the phone still has its session changes nothing.
    ended.add(null);
    await pumpEventQueue();
    expect(container.read(authControllerProvider).value?.uid, 'u1');

    await repo.signOut(); // the refresh was refused: the session is gone
    ended.add(null);
    await pumpEventQueue();
    expect(container.read(authControllerProvider).value, isNull);
  });

  test('closing the Google popup returns to idle — not an error state',
      () async {
    final container = _container(_CancellingAuthRepository());
    // Settle the initial build (signed out).
    await container.read(authControllerProvider.future);

    await container.read(authControllerProvider.notifier).signInWithGoogle();

    final state = container.read(authControllerProvider);
    // Backing out of a chooser is not a failure to explain; the person is
    // simply back where they were.
    expect(state.hasError, isFalse);
    expect(state.value, isNull);
  });

  test('Sign in with Apple signs the person in', () async {
    final container = _container(FakeAuthRepository());
    await container.read(authControllerProvider.future);

    await container.read(authControllerProvider.notifier).signInWithApple();

    expect(container.read(authControllerProvider).value?.uid, 'apple-uid');
  });

  test('closing the Apple sheet returns to idle, not an error state',
      () async {
    final container = _container(_CancellingAuthRepository());
    await container.read(authControllerProvider.future);

    await container.read(authControllerProvider.notifier).signInWithApple();

    final state = container.read(authControllerProvider);
    expect(state.hasError, isFalse);
    expect(state.value, isNull);
  });

  test('a failed profile write never blocks sign-in', () async {
    final container = _container(
      FakeAuthRepository(),
      users: _BrokenProfileRepository(),
    );
    await container.read(authControllerProvider.future);

    await container.read(authControllerProvider.notifier).signInWithGoogle();

    final state = container.read(authControllerProvider);
    expect(state.hasError, isFalse);
    expect(state.value, isNotNull);
  });

  test('a failed profile write retries cleanly on retryEnsureProfile', () async {
    final users = _FlakyProfileRepository();
    final container = _container(FakeAuthRepository(), users: users);
    await container.read(authControllerProvider.future);

    await container.read(authControllerProvider.notifier).signInWithGoogle();
    await pumpEventQueue();
    expect(users.attempts, 1);

    // Network comes back: retry ensures once and clears the pending retry.
    users.fail = false;
    await container.read(authControllerProvider.notifier).retryEnsureProfile();
    expect(users.attempts, 2);

    // Subsequent retries are no-ops once ensured.
    await container.read(authControllerProvider.notifier).retryEnsureProfile();
    expect(users.attempts, 2);
  });

  test('sign out clears the user', () async {
    final container = _container(
      FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Sunny Neighbour'),
      ),
    );
    expect(await container.read(authControllerProvider.future), isNotNull);

    await container.read(authControllerProvider.notifier).signOut();

    expect(container.read(authControllerProvider).value, isNull);
  });
}
