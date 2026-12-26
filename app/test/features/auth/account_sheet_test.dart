import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/features/auth/presentation/account_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The sheet on an iPhone with the keyboard up.
Future<void> _open(WidgetTester tester, FakeAuthRepository auth) async {
  tester.view
    ..physicalSize = const Size(393, 852)
    ..devicePixelRatio = 1
    ..viewInsets = const FakeViewPadding(bottom: 336);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [authRepositoryProvider.overrideWithValue(auth)],
    child: MaterialApp(
      theme: buildLightTheme(),
      home: const Scaffold(
        resizeToAvoidBottomInset: false,
        body: Align(
          alignment: Alignment.bottomCenter,
          child: FractionallySizedBox(heightFactor: 0.92, child: AccountSheet(toDo: 'add dogs')),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

/// Scrolls to [f] from wherever the list is: it builds only the rows near the
/// screen.
Future<void> _reach(WidgetTester tester, Finder f) async {
  final list = find.byType(Scrollable).first;
  if (f.evaluate().isEmpty) {
    tester.state<ScrollableState>(list).position.jumpTo(0);
    await tester.pumpAndSettle();
  }
  await tester.scrollUntilVisible(f, 100, scrollable: list);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String label, String text) async {
  final field = find.widgetWithText(TextFormField, label);
  await _reach(tester, field);
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester) async {
  final title = find.byKey(const Key('account-sheet-title')).hitTestable();
  expect(title, findsNothing, reason: 'the password is at the top of what shows');
  await tester.tap(find.byKey(const Key('account-sheet-submit')));
  await tester.pumpAndSettle();
  final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
  expect(list.position.pixels, 0, reason: 'or the title is cut off at the top');
}

// Seen on a simulator (sb51): the mail was on its way, and the sheet showed
// "Sign in" and nothing else; the note was above what the phone could show.
void main() {
  final phone = TargetPlatformVariant.only(TargetPlatform.iOS);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a new account: "Check your email" can be read', (tester) async {
    await _open(tester, FakeAuthRepository()..confirmEmails = true);
    await _type(tester, 'Your name', 'Asha');
    await _type(tester, 'Email', 'asha@example.test');
    await _type(tester, 'Password', 'a-password');
    await _submit(tester);
    expect(find.byKey(const Key('confirm-email-note')).hitTestable(), findsOneWidget);
  }, variant: phone);

  testWidgets('a wrong password can be read, the second time too', (tester) async {
    await _open(tester, FakeAuthRepository());
    await _reach(tester, find.byKey(const Key('account-sheet-mode')));
    await tester.tap(find.byKey(const Key('account-sheet-mode')));
    await tester.pumpAndSettle();
    await _type(tester, 'Email', 'asha@example.test');
    for (final password in ['wrong', 'wrong again']) {
      await _type(tester, 'Password', password);
      await _submit(tester);
      expect(find.text('That email and password don’t match.').hitTestable(), findsOneWidget);
    }
  }, variant: phone);
}
