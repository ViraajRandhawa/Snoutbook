import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/icons/phosphor_icons.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/widgets/large_title_scaffold.dart';

import '../../fakes/dead_buttons.dart';

/// An iPhone with a Dynamic Island.
const _notch = 59.0;
const _title = Key('title');

Widget _screen() => const LargeTitleScaffold(
      title: 'My dogs',
      titleKey: _title,
      trailing: Icon(Icons.settings, key: Key('gear')),
      slivers: [SliverToBoxAdapter(child: SizedBox(height: 2000))],
    );

Future<void> _pump(WidgetTester tester, {double textScale = 1}) async {
  await tester.pumpWidget(MaterialApp(
    theme: buildDarkTheme(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        padding: const EdgeInsets.only(top: _notch),
        textScaler: TextScaler.linear(textScale),
      ),
      child: child!,
    ),
    home: _screen(),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the title starts just under the status bar', (tester) async {
    await _pump(tester);
    final top = tester.getTopLeft(find.byKey(_title)).dy;
    expect(top, greaterThanOrEqualTo(_notch));
    expect(top, lessThan(_notch + 24));
    expect(tester.getTopLeft(find.byKey(const Key('gear'))).dy,
        greaterThanOrEqualTo(_notch));
  });

  testWidgets('large text stays under the status bar too', (tester) async {
    await _pump(tester, textScale: 3);
    expect(tester.takeException(), isNull);
    expect(tester.getTopLeft(find.byKey(_title)).dy,
        greaterThanOrEqualTo(_notch));
  });

  testWidgets('scrolling collapses it into the small title', (tester) async {
    await _pump(tester);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.byKey(_title), findsNothing);
    final small = tester.getRect(find.text('My dogs'));
    expect(small.top, greaterThanOrEqualTo(_notch));
    expect(small.bottom, lessThanOrEqualTo(_notch + 44));
    expect(find.byKey(const Key('gear')), findsOneWidget);
  });

  testWidgets('a bar button has its name on what is tapped (sb47)',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: Center(
        child: BarIconButton(
            icon: PhosphorIcons.gear(), label: 'Settings', onPressed: () {}),
      ),
    ));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets('a pushed screen keeps the bar with its back button',
      (tester) async {
    await _pump(tester);
    unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(
        CupertinoPageRoute<void>(builder: (_) => _screen())));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoSliverNavigationBar), findsOneWidget);
    expect(find.byType(CupertinoNavigationBarBackButton), findsOneWidget);
  });

  testWidgets('a screen reader can press Back, and it sits where the plain '
      'iOS bar has it', (tester) async {
    final semantics = tester.ensureSemantics();
    final back = find.byType(CupertinoNavigationBarBackButton);
    Future<void> push(Widget screen) async {
      unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(
          CupertinoPageRoute<void>(builder: (_) => screen)));
      await tester.pumpAndSettle();
    }

    await _pump(tester);
    await push(const Material(
      child: CustomScrollView(slivers: [
        CupertinoSliverNavigationBar(
            largeTitle: Text('My dogs'), transitionBetweenRoutes: false),
      ]),
    ));
    final plain = tester.getRect(back);
    await tester.tap(back);
    await tester.pumpAndSettle();

    await push(_screen());
    expect(tester.getRect(back), plain);
    expect(deadButtons(tester), isEmpty);
    // The button as the phone gets it: the merged node, not the part of it.
    tester.semantics.tap(find.semantics.byPredicate((node) =>
        !node.isMergedIntoParent && node.getSemanticsData().label == 'Back'));
    await tester.pumpAndSettle();
    expect(back, findsNothing);
    semantics.dispose();
  });
}
