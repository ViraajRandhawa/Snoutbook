import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/features/auth/application/signed_out.dart';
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

/// The sheet as a person opens it: over a page, the keyboard still down.
Future<void> _openOver(WidgetTester tester, FakeAuthRepository auth,
    {required Size size, double statusBar = 20, double text = 1}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1
    ..padding = FakeViewPadding(top: statusBar)
    ..viewPadding = FakeViewPadding(top: statusBar);
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      signedOutBrowsingProvider.overrideWithValue(true),
    ],
    child: MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => requireAccount(context, 'keep your dogs'),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

/// "I already have an account", and back.
Future<void> _switchMode(WidgetTester tester) async {
  final mode = find.byKey(const Key('account-sheet-mode'));
  await _reach(tester, mode);
  await tester.tap(mode);
  await tester.pumpAndSettle();
}

/// The phone's keyboard, [height] high (0: down).
Future<void> _keyboard(WidgetTester tester, double height) async {
  tester.view.viewInsets = FakeViewPadding(bottom: height);
  await tester.pumpAndSettle();
}

final _button = find.byKey(const Key('account-sheet-submit'));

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

  // Seen on a simulator (sb51): the keyboard grew its Passwords bar, and "Sign
  // in" was half behind it. 320 wide is an iPhone SE with Display Zoom.
  for (final (name, size, statusBar, keyboard, text) in [
    ('iPhone 17', const Size(402, 874), 62.0, 291.0, 1.0),
    ('small iPhone', const Size(320, 568), 20.0, 216.0, 1.0),
    ('small iPhone, large text', const Size(320, 568), 20.0, 216.0, 1.6),
    ('small iPhone, the largest text', const Size(320, 568), 20.0, 216.0, 3.1),
  ]) {
    for (final create in [true, false]) {
      testWidgets(
          '$name: "${create ? 'Create account' : 'Sign in'}" is above the keyboard, whichever field',
          (tester) async {
        await _openOver(tester, FakeAuthRepository(), size: size, statusBar: statusBar, text: text);
        if (!create) await _switchMode(tester);
        for (final label in [if (create) 'Your name', 'Email', 'Password']) {
          final field = find.widgetWithText(TextFormField, label);
          // Tapped where it is: scrolling to it first moves the button up too.
          if (field.hitTestable().evaluate().isEmpty) await _reach(tester, field);
          await tester.showKeyboard(field);
          // The second is with the Passwords bar.
          for (final height in [keyboard, keyboard + 44]) {
            await _keyboard(tester, height);
            final when = '$label, keyboard $height high';
            expect(_button.hitTestable(), findsOneWidget, reason: when);
            expect(tester.getRect(_button).bottom, lessThanOrEqualTo(size.height - height), reason: when);
            expect(find.descendant(of: field, matching: find.byType(EditableText)).hitTestable(), findsOneWidget,
                reason: '$when: what is typed can be read');
          }
          FocusManager.instance.primaryFocus?.unfocus();
          await _keyboard(tester, 0);
        }
        expect(tester.takeException(), isNull);
      }, variant: phone);
    }
  }

  testWidgets('a phone on its side: the field keeps the room, the button is a scroll away', (tester) async {
    await _openOver(tester, FakeAuthRepository(), size: const Size(800, 360));
    final password = find.widgetWithText(TextFormField, 'Password');
    await _reach(tester, password);
    await tester.showKeyboard(password);
    await _keyboard(tester, 200);
    expect(tester.takeException(), isNull);
    expect(find.descendant(of: password, matching: find.byType(EditableText)).hitTestable(), findsOneWidget);
    await _reach(tester, _button);
    expect(_button.hitTestable(), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('"at least 8 characters" isn’t said to who signs in', (tester) async {
    await _open(tester, FakeAuthRepository());
    await _type(tester, 'Password', 'short');
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(find.text('Passwords need at least 8 characters'), findsOneWidget);
    await _switchMode(tester);
    expect(find.text('Passwords need at least 8 characters'), findsNothing);
    expect(tester.widget<EditableText>(find.descendant(
        of: find.widgetWithText(TextFormField, 'Password'), matching: find.byType(EditableText))).controller.text, 'short');
  }, variant: phone);

  testWidgets('without the keyboard the button is under the fields', (tester) async {
    await _openOver(tester, FakeAuthRepository(), size: const Size(402, 874));
    double top(Finder f) => tester.getRect(f).top;
    final password = find.widgetWithText(TextFormField, 'Password');
    for (final height in [0.0, 335.0, 0.0]) {
      await _keyboard(tester, height);
      if (height > 0) continue;
      expect(top(_button), greaterThan(top(password)));
      expect(top(_button), lessThan(top(find.byKey(const Key('account-sheet-mode')))));
    }
  }, variant: phone);

  // The button is in reach while a wrong field isn't.
  for (final (email, message) in [
    ('', 'Enter your email'),
    ('asha@example.test', 'Passwords need at least 8 characters'),
  ]) {
    testWidgets('"$message" can be read on a small iPhone, and nothing is sent', (tester) async {
      final auth = FakeAuthRepository();
      await _openOver(tester, auth, size: const Size(320, 568));
      await _keyboard(tester, 260);
      if (email.isNotEmpty) await _type(tester, 'Email', email);
      await _type(tester, 'Your name', 'Asha');
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(find.text(message).hitTestable(), findsOneWidget);
      expect(auth.accounts, isEmpty);
    }, variant: phone);
  }

  testWidgets('the title follows "I already have an account", and back', (tester) async {
    await _open(tester, FakeAuthRepository());
    String title() => tester.widget<Text>(find.byKey(const Key('account-sheet-title'))).data!;
    Future<void> toTop() => _reach(tester, find.byKey(const Key('account-sheet-title')));
    expect(title(), 'Create an account to add dogs');
    await _switchMode(tester);
    await toTop();
    expect(title(), 'Sign in to add dogs');
    await _switchMode(tester);
    await toTop();
    expect(title(), 'Create an account to add dogs');
  }, variant: phone);

  testWidgets('what is typed stays in its field when the name goes and comes', (tester) async {
    await _open(tester, FakeAuthRepository());
    await _type(tester, 'Email', 'asha@example.test');
    await _switchMode(tester);
    await _switchMode(tester);
    await _type(tester, 'Your name', 'Asha');
    String typed(String label) => tester
        .widget<EditableText>(find.descendant(
            of: find.widgetWithText(TextFormField, label), matching: find.byType(EditableText)))
        .controller
        .text;
    expect((typed('Your name'), typed('Email')), ('Asha', 'asha@example.test'));
  }, variant: phone);

  testWidgets('the tick on the keyboard signs in', (tester) async {
    await _open(tester, FakeAuthRepository());
    await _switchMode(tester);
    await _type(tester, 'Email', 'asha@example.test');
    await _type(tester, 'Password', 'wrong');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('That email and password don’t match.').hitTestable(), findsOneWidget);
  }, variant: phone);

  testWidgets('the tick on the keyboard creates the account', (tester) async {
    final auth = FakeAuthRepository()..confirmEmails = true;
    await _open(tester, auth);
    await _type(tester, 'Your name', 'Asha');
    await _type(tester, 'Email', 'asha@example.test');
    await _type(tester, 'Password', 'a-password');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(auth.accounts.keys, ['asha@example.test']);
    expect(find.byKey(const Key('confirm-email-note')).hitTestable(), findsOneWidget);
  }, variant: phone);
}
