import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/main.dart';

// ADR-0016 confirmation evidence: the auth gate and its async flow are driven
// entirely through providers, so overriding the repository with a fake exercises
// the whole app WITHOUT Firebase.

ProviderScope _app(AuthRepository repo) {
  return ProviderScope(
    overrides: [authRepositoryProvider.overrideWithValue(repo)],
    child: const PawIdApp(),
  );
}

void main() {
  testWidgets('signed-out user lands on the sign-in screen', (tester) async {
    await tester.pumpWidget(_app(FakeAuthRepository()));
    await tester.pumpAndSettle();

    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('signed-in user lands on home', (tester) async {
    await tester.pumpWidget(
      _app(FakeAuthRepository(initialUser: const AppUser(uid: 'u1'))),
    );
    await tester.pumpAndSettle();

    expect(find.text('Signed in'), findsOneWidget);
  });

  testWidgets('signing in navigates from sign-in to home', (tester) async {
    await tester.pumpWidget(_app(FakeAuthRepository()));
    await tester.pumpAndSettle();
    expect(find.text('Sign in'), findsOneWidget);

    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Signed in'), findsOneWidget);
  });
}
