import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/main.dart';

// ADR-0016 confirmation evidence, extended to the beta: the whole app is driven
// through providers, so overriding the auth + dog repositories with fakes
// exercises real screens WITHOUT Firebase.

class _FakeDogRepository implements DogRepository {
  _FakeDogRepository(this._dogs);
  final List<Dog> _dogs;

  @override
  Stream<List<Dog>> watchDogs() => Stream.value(_dogs);

  @override
  Future<String> registerDog(DogDraft draft, {required String registeredBy}) async =>
      'new-id';

  @override
  Future<Dog?> getDog(String id) async {
    for (final dog in _dogs) {
      if (dog.id == id) return dog;
    }
    return null;
  }
}

ProviderScope _app(AuthRepository auth, {DogRepository? dogs}) {
  return ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      dogRepositoryProvider.overrideWithValue(dogs ?? _FakeDogRepository(const [])),
    ],
    child: const PawIdApp(),
  );
}

void main() {
  testWidgets('signed-out user lands on the welcome screen', (tester) async {
    await tester.pumpWidget(_app(FakeAuthRepository()));
    await tester.pumpAndSettle();

    expect(find.text('Get started'), findsOneWidget);
  });

  testWidgets('signed-in user lands on home', (tester) async {
    await tester.pumpWidget(
      _app(
        FakeAuthRepository(
          initialUser: const AppUser(uid: 'u1', displayName: 'Sunny Neighbour'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Register a dog'), findsOneWidget);
    expect(find.text('Scan a dog'), findsOneWidget);
  });

  testWidgets('signing in navigates from welcome to home', (tester) async {
    await tester.pumpWidget(_app(FakeAuthRepository()));
    await tester.pumpAndSettle();
    expect(find.text('Get started'), findsOneWidget);

    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();

    expect(find.text('Register a dog'), findsOneWidget);
  });

  // Regression: with FakeAuthRepository (which never fails) a sign-in error was
  // invisible — the router held on the splash spinner forever. Real auth fails
  // routinely (Anonymous sign-in disabled = TD-BETA-AUTH), so the failure has
  // to be visible and retryable.
  testWidgets('a failed sign-in shows why, instead of spinning forever',
      (tester) async {
    await tester.pumpWidget(
      _app(_FailingAuthRepository(AuthFailureKind.signInDisabled)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Anonymous'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    // The spinner must be gone: a stuck user with no message never reports it.
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('an auth error redirects off the splash gate to sign-in',
      (tester) async {
    // Errors while resolving the *initial* session must not strand the user on
    // the splash screen either.
    await tester.pumpWidget(
      _app(_FailingAuthRepository(AuthFailureKind.network, failOnStartup: true)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Couldn’t reach PawID'), findsOneWidget);
  });
}

class _FailingAuthRepository implements AuthRepository {
  _FailingAuthRepository(this.kind, {this.failOnStartup = false});

  final AuthFailureKind kind;
  final bool failOnStartup;

  @override
  Future<AppUser?> currentUser() async {
    if (failOnStartup) throw AuthFailure(kind);
    return null;
  }

  @override
  Future<AppUser> signIn() async => throw AuthFailure(kind);

  @override
  Future<void> signOut() async {}
}
