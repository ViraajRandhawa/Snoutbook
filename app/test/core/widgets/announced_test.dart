import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/widgets/notebook/notebook_message.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/features/auth/presentation/sign_in_screen.dart';

import '../../fakes/spoken.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
      MaterialApp(theme: buildLightTheme(), home: Scaffold(body: child)));

  testWidgets('a page that could not load says so, then what to do (sb52)',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await show(
        tester,
        NotebookMessage(
          error: true,
          title: 'Sorry, we couldn’t load your dogs',
          subtitle: 'Check your connection and try again.',
          action: TextButton(onPressed: () {}, child: const Text('Try again')),
        ));
    expect(announced(tester), ['Sorry, we couldn’t load your dogs']);
    expect(spoken(tester), [
      'Sorry, we couldn’t load your dogs',
      'Check your connection and try again.',
      'Try again',
    ]);
    semantics.dispose();
  });

  testWidgets('an empty page is not announced (sb52)', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester,
        const NotebookMessage(title: 'No dogs yet', subtitle: 'Add one.'));
    expect(announced(tester), isEmpty);
    semantics.dispose();
  });

  testWidgets('why a sign-in failed is announced (sb52)', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(
        tester,
        const AuthErrorCard(
            error: AuthFailure(AuthFailureKind.invalidCredentials)));
    expect(announced(tester), ['That email and password don’t match.']);
    semantics.dispose();
  });
}
