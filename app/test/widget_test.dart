import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ADR-0016 confirmation evidence, extended through F-002: the whole app is
// driven through providers, so overriding the auth + dog + user repositories
// with fakes exercises real screens WITHOUT Firebase.

class _FakeDogRepository implements DogRepository {
  _FakeDogRepository(this._dogs);
  final List<Dog> _dogs;

  /// Drafts submitted through the wizard, for assertions.
  final List<DogDraft> registered = [];

  @override
  Stream<List<Dog>> watchDogs() => Stream.value(_dogs);

  @override
  Future<String> registerDog(
    DogDraft draft, {
    required String registeredBy,
  }) async {
    registered.add(draft);
    return 'new-id';
  }

  @override
  Future<Dog?> getDog(String id) async {
    for (final dog in _dogs) {
      if (dog.id == id) return dog;
    }
    return null;
  }

  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) => Stream.value(const []);

  @override
  Future<void> updateDetails(String dogId, DogDetails details) async {}

  @override
  Future<void> addBodyPhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy}) async {}
}

/// Records `ensureProfile` calls so tests can assert the `users/{uid}`
/// lifecycle (F002-T2) without Firestore.
class _RecordingUserRepository implements UserRepository {
  final List<AppUser> ensured = [];

  @override
  Future<void> ensureProfile(AppUser user) async => ensured.add(user);

  @override
  Future<String?> displayNameOf(String uid) async => null;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

ProviderScope _app(
  AuthRepository auth, {
  DogRepository? dogs,
  UserRepository? users,
}) {
  return ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      dogRepositoryProvider.overrideWithValue(
        dogs ?? _FakeDogRepository(const []),
      ),
      userRepositoryProvider.overrideWithValue(
        users ?? _RecordingUserRepository(),
      ),
    ],
    child: const PawIdApp(),
  );
}

void main() {
  setUp(() {
    // Some screens read local flags from shared_preferences.
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpApp(WidgetTester tester, Widget app) async {
    // A phone-tall viewport: the default 800x600 test surface cuts auth
    // screens mid-form, and lazily-built ListView children below the fold
    // simply don't exist to finders.
    tester.view.physicalSize = const Size(810, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app);
    await settle(tester);
  }

  testWidgets('signed-out user lands on the welcome screen', (tester) async {
    await pumpApp(tester, _app(FakeAuthRepository()));
    await settle(tester);

    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('signed-in user lands on the scanner, with the menu', (
    tester,
  ) async {
    await pumpApp(
      tester,
      _app(
        FakeAuthRepository(
          initialUser: const AppUser(uid: 'u1', displayName: 'Sunny Neighbour'),
        ),
      ),
    );
    await settle(tester);

    // "Scan" is both the scanner's title and its menu label.
    expect(find.text('Scan'), findsWidgets);
    expect(find.text('My dogs'), findsOneWidget);
    expect(find.text('Add dog'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
  });

  testWidgets('the menu switches tabs and stays put', (tester) async {
    await pumpApp(
      tester,
      _app(
        FakeAuthRepository(
          initialUser: const AppUser(uid: 'u1', displayName: 'Sunny Neighbour'),
        ),
      ),
    );

    await tester.tap(find.text('My dogs'));
    await settle(tester);

    expect(find.text('No dogs yet'), findsOneWidget);
    expect(find.text('Add dog'), findsOneWidget);
  });

  testWidgets('guest sign-in navigates from welcome to the scanner', (
    tester,
  ) async {
    await pumpApp(tester, _app(FakeAuthRepository()));

    await tester.scrollUntilVisible(
      find.text('Continue without an account'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Continue without an account'));
    await settle(tester);

    expect(find.text('Add dog'), findsOneWidget);
  });

  testWidgets('email sign-in works and ensures the users/{uid} profile', (
    tester,
  ) async {
    final auth = FakeAuthRepository()
      ..accounts['viraaj@example.com'] = ('correct-horse', 'Viraaj');
    final users = _RecordingUserRepository();

    await pumpApp(tester, _app(auth, users: users));
    await settle(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'viraaj@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'correct-horse',
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await settle(tester);

    expect(find.text('Add dog'), findsOneWidget);
    // F002-T2: first sign-in created (or repaired) the profile doc.
    expect(users.ensured.map((u) => u.displayName), contains('Viraaj'));
  });

  // F-002 AC3: a wrong password gets an inline human message — no code, no
  // dialog wall — and leaves the person on the sign-in screen to retry.
  testWidgets('a wrong password shows an inline human message', (tester) async {
    final auth = FakeAuthRepository()
      ..accounts['viraaj@example.com'] = ('correct-horse', 'Viraaj');

    await pumpApp(tester, _app(auth));
    await settle(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'viraaj@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'wrong',
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await settle(tester);

    expect(find.textContaining('don’t match'), findsOneWidget);
    // Still on the sign-in screen, retryable, and the spinner is gone.
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('create account: short password blocks, valid form signs in', (
    tester,
  ) async {
    final auth = FakeAuthRepository();

    await pumpApp(tester, _app(auth));
    await settle(tester);

    await tester.scrollUntilVisible(
      find.text('Create account'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Create account'));
    await settle(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Your name'),
      'Viraaj',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'viraaj@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'short',
    );
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Create account'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await settle(tester);

    // 8-char minimum (security.md) enforced inline before any network call.
    expect(find.text('Passwords need at least 8 characters'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'long-enough-now',
    );
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Create account'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await settle(tester);

    expect(find.text('Add dog'), findsOneWidget);
    expect(auth.accounts.containsKey('viraaj@example.com'), isTrue);
  });

  testWidgets('password reset fires from the sign-in screen', (tester) async {
    final auth = FakeAuthRepository();

    await pumpApp(tester, _app(auth));
    await settle(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'viraaj@example.com',
    );
    await tester.scrollUntilVisible(
      find.text('Forgot password?'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Forgot password?'));
    await settle(tester);

    expect(auth.resetEmails, ['viraaj@example.com']);
    // Same copy whether or not the account exists (no enumeration).
    expect(find.textContaining('reset email is on its way'), findsOneWidget);
  });

  // Regression: with a never-failing fake, a sign-in error was invisible — the
  // router held on the splash spinner forever. Real auth fails routinely, so
  // the failure has to be visible and retryable.
  testWidgets('a failed sign-in shows why, instead of spinning forever', (
    tester,
  ) async {
    await pumpApp(
      tester,
      _app(_FailingAuthRepository(AuthFailureKind.signInDisabled)),
    );
    await settle(tester);

    await tester.scrollUntilVisible(
      find.text('Continue without an account'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Continue without an account'));
    await settle(tester);

    expect(find.textContaining('isn’t available'), findsOneWidget);
    expect(find.text('Try again as a guest'), findsOneWidget);
    // The spinner must be gone: a stuck user with no message never reports it.
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('an auth error redirects off the splash gate to sign-in', (
    tester,
  ) async {
    // Errors while resolving the *initial* session must not strand the user on
    // the splash screen either.
    await pumpApp(
      tester,
      _app(
        _FailingAuthRepository(AuthFailureKind.network, failOnStartup: true),
      ),
    );
    // Ends on sign-in, which has no shimmer, so this one can settle normally.
    await tester.pumpAndSettle();

    expect(find.textContaining('couldn’t reach Snoutbook'), findsOneWidget);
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
  Future<String?> idToken({bool forceRefresh = false}) async => null;

  @override
  Future<AppUser> signInWithEmail(String email, String password) =>
      throw AuthFailure(kind);

  @override
  Future<AppUser> createAccount({
    required String displayName,
    required String email,
    required String password,
  }) => throw AuthFailure(kind);

  @override
  Future<AppUser> signInWithGoogle() => throw AuthFailure(kind);

  @override
  Future<AppUser> signInWithApple() => throw AuthFailure(kind);

  @override
  Future<AppUser> signInAsGuest() => throw AuthFailure(kind);

  @override
  Future<void> sendPasswordReset(String email) => throw AuthFailure(kind);

  @override
  Future<void> signOut() async {}

  @override
  Future<void> updateDisplayName(String displayName) => throw AuthFailure(kind);

  @override
  Future<void> deleteAccount() => throw AuthFailure(kind);

  @override
  Future<void> reauthenticate({String? password}) => throw AuthFailure(kind);
}

/// The scanner's skeleton shimmers until the camera answers. In tests it never
/// does, so pumpAndSettle would never return; a timed pump covers the route
/// changes and chained fake futures these tests wait on.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
