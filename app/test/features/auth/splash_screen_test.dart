import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/users/age_confirmation_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/presentation/splash_screen.dart';

class _NoopUsers implements UserRepository {
  @override
  Future<void> ensureProfile(AppUser user) async {}

  @override
  Future<String?> displayNameOf(String uid) async => null;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

class _FlakyAuth extends FakeAuthRepository {
  bool fail = true;
  int calls = 0;

  @override
  Future<AppUser?> currentUser() async {
    calls++;
    if (fail) throw Exception('offline');
    return const AppUser(uid: 'u1', displayName: 'Asha');
  }
}

void main() {
  testWidgets('shows offline message and retries auth on launch',
      (tester) async {
    final auth = _FlakyAuth();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        userRepositoryProvider.overrideWithValue(_NoopUsers()),
        ageConfirmationRepositoryProvider
            .overrideWithValue(const PreconfirmedAgeConfirmationRepository()),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: const SplashScreen()),
    ));
    // Zero-length pumps: no time passes, so Riverpod's own retry stays put.
    await tester.pump();

    expect(find.byKey(const Key('splash-offline')), findsOneWidget);
    expect(find.text('You appear to be offline'), findsOneWidget);
    expect(auth.calls, 1);

    auth.fail = false;
    await tester.tap(find.byKey(const Key('splash-retry')));
    // Not pumpAndSettle: the skeleton's shimmer never stops.
    await tester.pump();
    await tester.pump();
    expect(auth.calls, 2);
    expect(find.byKey(const Key('splash-offline')), findsNothing);
  });
}
