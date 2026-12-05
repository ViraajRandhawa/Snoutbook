import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/legal/legal_links.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/shell/application/policy_notice.dart';
import 'package:pawid/features/shell/presentation/policy_notice_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _me = AppUser(uid: 'u1', displayName: 'Sunny Neighbour');
const _date = '2026-12-05';
const _title = kPolicyNoticeTitle;

class _Users implements UserRepository {
  @override
  Future<void> ensureProfile(AppUser user) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late List<Uri> opened;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    opened = [];
  });

  Future<void> pump(WidgetTester tester,
      {AppUser? user = _me, String date = _date}) async {
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [
        authRepositoryProvider
            .overrideWithValue(FakeAuthRepository(initialUser: user)),
        userRepositoryProvider.overrideWithValue(_Users()),
        policyDateProvider.overrideWithValue(date),
        linkOpenerProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
      child: MaterialApp(
        theme: buildLightTheme(),
        home: const Scaffold(bottomNavigationBar: PolicyNoticeCard()),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<String?> stored() async =>
      (await SharedPreferences.getInstance()).getString(policySeenKey('u1'));

  testWidgets('someone never told is told, small, what changed one tap away',
      (tester) async {
    await pump(tester);
    expect(find.text(_title), findsOneWidget);
    expect(find.text(kPolicyNoticeShort), findsOneWidget);
    for (final line in kPolicyNoticeLines) {
      expect(find.text(line), findsNothing);
    }
    // A row: title, one line and the buttons (with the group's 22 pt gap).
    expect(tester.getSize(find.byType(PolicyNoticeCard)).height,
        lessThan(160));
    expect(find.byKey(const Key('policy-row')), findsOneWidget);

    await tester.tap(find.text(_title));
    await tester.pumpAndSettle();
    for (final line in kPolicyNoticeLines) {
      expect(find.text(line), findsOneWidget);
    }
    // Showing it is not yet having seen it.
    expect(await stored(), isNull);
  });

  testWidgets('someone told of an older policy is told again', (tester) async {
    SharedPreferences.setMockInitialValues({policySeenKey('u1'): '2026-12-04'});
    await pump(tester);
    expect(find.text(_title), findsOneWidget);
  });

  testWidgets('someone told of this policy is not', (tester) async {
    SharedPreferences.setMockInitialValues({policySeenKey('u1'): _date});
    await pump(tester);
    expect(find.text(_title), findsNothing);
  });

  testWidgets('OK closes it for good', (tester) async {
    await pump(tester);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text(_title), findsNothing);
    expect(await stored(), _date);

    await pump(tester);
    expect(find.text(_title), findsNothing);
  });

  testWidgets('the link opens the live policy and the notice stays',
      (tester) async {
    await pump(tester);
    await tester.tap(find.text('Read the Privacy Policy'));
    await tester.pumpAndSettle();
    expect(opened, [kPrivacyPolicyUrl]);
    expect(find.text(_title), findsOneWidget);
  });

  testWidgets('nobody signed in, nobody told', (tester) async {
    await pump(tester, user: null);
    expect(find.text(_title), findsNothing);
  });

  testWidgets('another account on the same phone is told', (tester) async {
    SharedPreferences.setMockInitialValues({policySeenKey('u1'): _date});
    await pump(tester,
        user: const AppUser(uid: 'u2', displayName: 'Other Neighbour'));
    expect(find.text(_title), findsOneWidget);
  });

  testWidgets('a build without a policy date shows and stores nothing',
      (tester) async {
    await pump(tester, date: kPolicyDatePlaceholder);
    expect(find.text(_title), findsNothing);
    final container = ProviderScope.containerOf(
        tester.element(find.byType(PolicyNoticeCard)));
    await container.read(policyNoticeProvider.notifier).seen('u1');
    expect(await stored(), isNull);
  });
}
