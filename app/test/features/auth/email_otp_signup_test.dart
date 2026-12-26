import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/auth/application/email_otp_signup.dart';
import 'package:pawid/features/auth/presentation/create_account_screen.dart';
import 'package:pawid/features/auth/presentation/set_password_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/small_phone.dart';

class _FakeOtpAuth implements EmailOtpAuth {
  final sent = <String>[];
  String? savedPassword;

  /// Thrown by the next calls.
  Object? fail;

  @override
  Future<void> sendSignUpLink(String email) async {
    if (fail case final e?) throw e;
    sent.add(email);
  }

  @override
  Future<void> setPassword(String password) async {
    if (fail case final e?) throw e;
    savedPassword = password;
  }
}

class _NoopUsers implements UserRepository {
  @override
  Future<void> ensureProfile(AppUser user) async {}

  @override
  Future<String?> displayNameOf(String uid) async => null;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

/// The session can't be taken off the phone.
class _StuckAuth extends FakeAuthRepository {
  _StuckAuth()
      : super(initialUser: const AppUser(uid: 'me', displayName: 'Asha'));

  /// Whoever signed in while [hold] kept the sign-out waiting.
  AppUser? next;
  Completer<void>? hold;

  @override
  Future<AppUser?> currentUser() async => next ?? await super.currentUser();

  @override
  Future<void> signOut() async {
    await hold?.future;
    throw Exception('locked');
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('email sign-up sends OTP link and shows check-your-email screen',
      (tester) async {
    final otp = _FakeOtpAuth();
    final container = ProviderContainer(overrides: [
      authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
      emailOtpAuthProvider.overrideWithValue(otp),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildLightTheme(),
        home: const CreateAccountScreen(),
      ),
    ));

    await tester.enterText(find.byKey(const Key('otp-email')), 'asha@example.com');
    await tester.tap(find.byKey(const Key('otp-send')));
    await tester.pumpAndSettle();

    expect(otp.sent, ['asha@example.com']);
    expect(find.text('Check your email'), findsWidgets);
    expect(container.read(pendingPasswordProvider), isTrue);

    await tester.tap(find.byKey(const Key('otp-resend')));
    await tester.pumpAndSettle();
    expect(otp.sent, ['asha@example.com', 'asha@example.com']);
  });

  test('signing in another way drops the pending password step', () async {
    final container = ProviderContainer(overrides: [
      authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
      userRepositoryProvider.overrideWithValue(_NoopUsers()),
      pendingPasswordProvider.overrideWith(() => PendingPassword(true)),
    ]);
    addTearDown(container.dispose);
    await container.read(authControllerProvider.future);

    await container.read(authControllerProvider.notifier).signInWithGoogle();

    expect(container.read(pendingPasswordProvider), isFalse);
  });

  testWidgets('SetPasswordScreen validates match and clears pending flag',
      (tester) async {
    final otp = _FakeOtpAuth();
    final container = ProviderContainer(overrides: [
      authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
      emailOtpAuthProvider.overrideWithValue(otp),
      pendingPasswordProvider.overrideWith(() => PendingPassword(true)),
    ]);
    addTearDown(container.dispose);

    final router = GoRouter(
      initialLocation: '/set-password',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('home'))),
        GoRoute(path: '/set-password', builder: (_, _) => const SetPasswordScreen()),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: buildLightTheme(),
        routerConfig: router,
      ),
    ));

    await tester.enterText(find.byKey(const Key('set-password-field')), 'secret123');
    await tester.enterText(find.byKey(const Key('set-password-again')), 'other123');
    await tester.tap(find.byKey(const Key('set-password-save')));
    await tester.pumpAndSettle();
    expect(find.text('Passwords don’t match'), findsOneWidget);
    expect(otp.savedPassword, isNull);

    await tester.enterText(find.byKey(const Key('set-password-again')), 'secret123');
    await tester.tap(find.byKey(const Key('set-password-save')));
    await tester.pumpAndSettle();
    expect(otp.savedPassword, 'secret123');
    expect(container.read(pendingPasswordProvider), isFalse);
  });

  testWidgets('Resend too soon says to wait, not to check the connection (sb43)',
      (tester) async {
    final otp = _FakeOtpAuth();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        emailOtpAuthProvider.overrideWithValue(otp),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: const CreateAccountScreen()),
    ));
    await tester.enterText(find.byKey(const Key('otp-email')), 'asha@example.com');

    // Refused the first time: no link went out, so none is claimed.
    otp.fail = const AuthFailure(AuthFailureKind.tooSoon);
    await tester.tap(find.byKey(const Key('otp-send')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Too many tries'), findsOneWidget);
    expect(find.textContaining('just sent'), findsNothing);

    otp.fail = null;
    await tester.tap(find.byKey(const Key('otp-send')));
    await tester.pumpAndSettle();

    otp.fail = const AuthFailure(AuthFailureKind.tooSoon);
    await tester.tap(find.byKey(const Key('otp-resend')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Wait a minute'), findsOneWidget);
    expect(find.textContaining('Check your connection'), findsNothing);
  });

  testWidgets('"Confirm password" is whole at the largest text (sb52)',
      (tester) async {
    smallPhoneLargestText(tester);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        emailOtpAuthProvider.overrideWithValue(_FakeOtpAuth()),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: const SetPasswordScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Confirm password'), 100,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expectWhole(tester, 'Confirm password');
  });

  testWidgets('a password the server calls weak is said to be weak (sb43)', (tester) async {
    final otp = _FakeOtpAuth()..fail = const AuthFailure(AuthFailureKind.weakPassword);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        emailOtpAuthProvider.overrideWithValue(otp),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: const SetPasswordScreen()),
    ));
    await tester.enterText(find.byKey(const Key('set-password-field')), 'password');
    await tester.enterText(find.byKey(const Key('set-password-again')), 'password');
    await tester.tap(find.byKey(const Key('set-password-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('too easy to guess'), findsOneWidget);
    expect(find.textContaining('Check your connection'), findsNothing);
  });

  Future<ProviderContainer> pumpSetPassword(
      WidgetTester tester, _FakeOtpAuth otp, {AuthRepository? auth}) async {
    final container = ProviderContainer(overrides: [
      authRepositoryProvider.overrideWithValue(auth ??
          FakeAuthRepository(
              initialUser: const AppUser(uid: 'me', displayName: 'Asha'))),
      userRepositoryProvider.overrideWithValue(_NoopUsers()),
      emailOtpAuthProvider.overrideWithValue(otp),
      pendingPasswordProvider.overrideWith(() => PendingPassword(true)),
    ]);
    addTearDown(container.dispose);
    await container.read(authControllerProvider.future);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: buildLightTheme(), home: const SetPasswordScreen()),
    ));
    return container;
  }

  // The router holds everyone with a password to set on this page, after a
  // restart too: without a way out, a password that won't save locks them in.
  testWidgets('Set a password can be left by signing out (sb47)', (tester) async {
    final container = await pumpSetPassword(tester, _FakeOtpAuth());
    await tester.tap(find.byKey(const Key('set-password-sign-out')));
    await tester.pumpAndSettle();
    expect(container.read(currentUserProvider), isNull);
    expect(container.read(pendingPasswordProvider), isFalse,
        reason: 'the next sign-in must not land here again');
  });

  testWidgets('a sign-out that failed still asks for the password (sb47)',
      (tester) async {
    final container =
        await pumpSetPassword(tester, _FakeOtpAuth(), auth: _StuckAuth());
    await tester.tap(find.byKey(const Key('set-password-sign-out')));
    await tester.pumpAndSettle();
    expect(container.read(currentUserProvider), isNotNull);
    expect(container.read(pendingPasswordProvider), isTrue);
  });

  testWidgets('a late failed sign-out does not ask the next person (sb47)',
      (tester) async {
    final auth = _StuckAuth()..hold = Completer<void>();
    final container = await pumpSetPassword(tester, _FakeOtpAuth(), auth: auth);
    await tester.tap(find.byKey(const Key('set-password-sign-out')));
    await tester.pump();
    auth.next = const AppUser(uid: 'other', displayName: 'Bela');
    auth.hold!.complete();
    await tester.pumpAndSettle();
    expect(container.read(currentUserProvider)?.uid, 'other');
    expect(container.read(pendingPasswordProvider), isFalse);
  });

  testWidgets('a password the server would not save: not the connection (sb47)',
      (tester) async {
    final otp = _FakeOtpAuth()..fail = const AuthFailure(AuthFailureKind.unknown);
    await pumpSetPassword(tester, otp);
    Future<void> save() async {
      await tester.enterText(find.byKey(const Key('set-password-field')), 'secret123');
      await tester.enterText(find.byKey(const Key('set-password-again')), 'secret123');
      await tester.tap(find.byKey(const Key('set-password-save')));
      await tester.pumpAndSettle();
    }

    await save();
    expect(find.byKey(const Key('set-password-error')), findsOneWidget);
    expect(find.textContaining('Check your connection'), findsNothing);

    otp.fail = const AuthFailure(AuthFailureKind.network);
    await save();
    expect(find.textContaining('Check your connection'), findsOneWidget);
  });

  testWidgets('large text: the password hint and its error are not cut (sb47)',
      (tester) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSetPassword(tester, _FakeOtpAuth());
    bool cut(String text) => tester
        .renderObject<RenderParagraph>(find.descendant(
            of: find.text(text), matching: find.byType(RichText)))
        .didExceedMaxLines;
    expect(cut('At least 8 characters'), isFalse);
    final save = find.byKey(const Key('set-password-save'));
    final page = find.byType(ListView);
    await tester.dragUntilVisible(save, page, const Offset(0, -100));
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
        find.text('Passwords need at least 8 characters'),
        page,
        const Offset(0, 100));
    expect(cut('Passwords need at least 8 characters'), isFalse);
  });
}
