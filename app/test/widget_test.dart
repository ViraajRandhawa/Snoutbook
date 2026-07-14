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
      _app(FakeAuthRepository(initialUser: const AppUser(uid: 'u1'))),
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
}
