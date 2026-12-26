import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/push/push_repository.dart';
import 'package:pawid/features/settings/presentation/settings_screen.dart';
import 'package:pawid/core/legal/legal_links.dart';
import 'package:pawid/features/welcome/application/intro_seen.dart';
import 'package:pawid/features/welcome/presentation/welcome_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/spoken.dart';
import '../../fakes/small_phone.dart';

class _SpyPushRepo implements PushRepository {
  int requests = 0;

  @override
  Future<bool> allowed() async => false;

  @override
  Future<bool> canAsk() async => true;

  @override
  Future<bool> requestPermission() async {
    requests++;
    return true;
  }

  @override
  Future<String?> token() async => null;

  @override
  Future<void> subscribe(String topic) async {}

  @override
  Future<void> unsubscribe(String topic) async {}

  @override
  Future<void> deleteToken() async {}

  @override
  Future<void> saveToken(String uid, String token, {required bool dogScanned}) async {}

  @override
  Future<void> removeToken(String uid, String token) async {}

  @override
  Future<Future<void> Function()> detach(
          String uid, String? token, List<String> topics) async =>
      () async {};

  @override
  Stream<Map<String, Object?>> taps() => const Stream.empty();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the intro does not promise matching, which is off (sb44)', () {
    for (final page in kIntroPages) {
      expect('${page.stamp} ${page.title} ${page.body}'.toLowerCase(),
          isNot(contains('match')));
    }
  });

  Future<void> pumpWelcome(WidgetTester tester, _SpyPushRepo? push) async {
    final router = GoRouter(
      initialLocation: '/welcome',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('home'))),
        GoRoute(path: '/welcome', builder: (_, _) => const WelcomeScreen()),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        pushRepositoryProvider.overrideWithValue(push),
        introSeenProvider.overrideWith(() => IntroSeen(false)),
      ],
      child: MaterialApp.router(theme: buildLightTheme(), routerConfig: router),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('walks 4 pages in order; Not now skips permission request',
      (tester) async {
    final push = _SpyPushRepo();
    await pumpWelcome(tester, push);

    expect(kIntroPages, hasLength(4));
    for (var i = 0; i < 3; i++) {
      expect(find.text(kIntroPages[i].title), findsOneWidget);
      await tester.tap(find.byKey(const Key('intro-next')));
      await tester.pumpAndSettle();
    }
    expect(find.text('Want updates near you?'), findsOneWidget);
    expect(find.text('WHAT YOU’D GET'), findsOneWidget);
    await tester.tap(find.byKey(const Key('intro-not-now')));
    await tester.pumpAndSettle();

    expect(push.requests, 0);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('largest text on a small phone: the pictures fit (sb52)',
      (tester) async {
    smallPhoneLargestText(tester);
    await pumpWelcome(tester, _SpyPushRepo());
    for (var i = 0; i < 3; i++) {
      expect(tester.takeException(), isNull, reason: 'page ${i + 1}');
      await tester.tap(find.byKey(const Key('intro-next')));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull, reason: 'page 4');
  });

  testWidgets('dark mode: the drawn tag and the picked pin can be read (sb43)',
      (tester) async {
    double contrast(Color a, Color b) {
      final (x, y) = (a.computeLuminance(), b.computeLuminance());
      return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
    }

    final router = GoRouter(
      initialLocation: '/welcome',
      routes: [GoRoute(path: '/welcome', builder: (_, _) => const WelcomeScreen())],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        pushRepositoryProvider.overrideWithValue(_SpyPushRepo()),
        introSeenProvider.overrideWith(() => IntroSeen(false)),
      ],
      child: MaterialApp.router(theme: buildDarkTheme(), routerConfig: router),
    ));
    await tester.pumpAndSettle();

    void readable(String label) {
      final text = find.text(label);
      final box = tester.widget<Container>(
          find.ancestor(of: text, matching: find.byType(Container)).first);
      final fill = (box.decoration! as BoxDecoration).color!;
      final ink = tester.widget<Text>(text).style!.color!;
      expect(contrast(ink, fill), greaterThan(4.5), reason: label);
    }

    readable('EAR NOTCH');
    readable('FRIENDLY');
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const Key('intro-next')));
      await tester.pumpAndSettle();
    }
    readable('B');
    readable('M');
  });

  testWidgets('Turn on notifications on page 4 requests permission once',
      (tester) async {
    final push = _SpyPushRepo();
    await pumpWelcome(tester, push);

    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const Key('intro-next')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const Key('intro-next')));
    await tester.pumpAndSettle();

    expect(push.requests, 1);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('no push here (Android): no notifications page, no switch row',
      (tester) async {
    await pumpWelcome(tester, null);
    expect(find.text('FIELD NOTEBOOK · 1 / 3'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const Key('intro-next')));
      await tester.pumpAndSettle();
    }
    expect(find.text('Look around first'), findsOneWidget);
    expect(find.byKey(const Key('intro-not-now')), findsNothing);
    await tester.tap(find.text('Look around'));
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);

    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(
            initialUser: const AppUser(uid: 'u1', displayName: 'Asha'),
          ),
        ),
        pushRepositoryProvider.overrideWithValue(null),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: const SettingsScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Name'), findsOneWidget);
    expect(find.text('Dog updates'), findsNothing);
  });

  testWidgets('Settings shows Dog updates row', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(
            initialUser: const AppUser(uid: 'u1', displayName: 'Asha'),
          ),
        ),
        pushRepositoryProvider.overrideWithValue(_SpyPushRepo()),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: const SettingsScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Dog updates'), findsOneWidget);
  });

  testWidgets('Settings rows are buttons, read with their value (sb52)',
      (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view
      ..physicalSize = const Size(400, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(
            initialUser: const AppUser(uid: 'u1', displayName: 'Asha'),
          ),
        ),
        pushRepositoryProvider.overrideWithValue(_SpyPushRepo()),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: const SettingsScreen()),
    ));
    await tester.pumpAndSettle();
    expect(unmarkedButtons(tester), isEmpty);
    expect(headings(tester), containsAllInOrder(['Settings', 'ABOUT']));
    expect(
      spoken(tester),
      containsAllInOrder([
        'Name\nAsha',
        'Dog updates',
        'ABOUT',
        'Privacy Policy',
        'Contact support\n$kSupportEmail',
        'Sign out',
      ]),
    );
    semantics.dispose();
  });

  testWidgets('Settings shows both contact addresses in full on a small phone (sb43)',
      (tester) async {
    tester.view
      ..physicalSize = const Size(320, 3000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(
            initialUser: const AppUser(uid: 'u1', displayName: 'Asha'),
          ),
        ),
        pushRepositoryProvider.overrideWithValue(_SpyPushRepo()),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: const SettingsScreen()),
    ));
    await tester.pumpAndSettle();
    for (final address in [kGrievanceEmail, kSupportEmail]) {
      final text = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.text(address), matching: find.byType(RichText)));
      expect(text.didExceedMaxLines, isFalse, reason: address);
    }
  });
}
