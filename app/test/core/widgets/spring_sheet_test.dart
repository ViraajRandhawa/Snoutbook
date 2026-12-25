import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/widgets/spring_sheet.dart';

const _handle = Key('spring-sheet-handle');

Future<void> _open(WidgetTester tester, {bool list = true}) async {
  await tester.pumpWidget(MaterialApp(
    theme: buildLightTheme(),
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => showSpringSheet<void>(
              context: context,
              heightFactor: list ? 0.6 : null,
              builder: (context, scroll) => list
                  ? ListView(
                      controller: scroll,
                      children: [
                        for (var i = 0; i < 40; i++)
                          SizedBox(height: 48, child: Text('item $i')),
                      ],
                    )
                  : const SizedBox(height: 300, child: Text('short sheet')),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

double _offset(WidgetTester tester) =>
    tester.state<SpringSheetState>(find.byType(SpringSheet)).offset;

void main() {
  testWidgets('a screen reader closes it with a button, first in the sheet, '
      'and scrolling never drags it', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester, list: false);
    final nodes = tester.semantics.simulatedAccessibilityTraversal().toList();
    expect(nodes.first, isSemantics(label: 'Close', isButton: true, hasTapAction: true, hasDismissAction: true));
    for (final n in nodes) {
      expect(n.getSemanticsData().hasAction(SemanticsAction.scrollDown), isFalse,
          reason: 'a scroll down would drag the sheet shut');
    }
    expect(find.semantics.byLabel('short sheet'), findsOne,
        reason: 'the content is read on its own, not as part of the handle');

    tester.semantics.tap(find.semantics.byLabel('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(SpringSheet), findsNothing);
    semantics.dispose();
  });

  testWidgets('a fast swipe up on the handle leaves it open, in place',
      (tester) async {
    await _open(tester);
    final top = tester.getTopLeft(find.byKey(_handle)).dy;
    await tester.fling(find.byKey(_handle), const Offset(0, -400), 4000);
    await tester.pumpAndSettle();
    expect(find.byType(SpringSheet), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(_handle)).dy, top);
    expect(_offset(tester), 0);
  });

  testWidgets('a fast swipe up on the list scrolls it, the sheet stays put',
      (tester) async {
    await _open(tester);
    final top = tester.getTopLeft(find.byKey(_handle)).dy;
    await tester.fling(find.text('item 3'), const Offset(0, -400), 4000);
    await tester.pumpAndSettle();
    expect(find.byType(SpringSheet), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(_handle)).dy, top);
    expect(find.text('item 0'), findsNothing, reason: 'the list scrolled');
  });

  testWidgets('a slow drag down under half its height springs back',
      (tester) async {
    await _open(tester);
    final h = tester.getSize(find.byType(SpringSheet)).height;
    final top = tester.getTopLeft(find.byKey(_handle)).dy;
    await tester.timedDrag(find.byKey(_handle), Offset(0, h * 0.35),
        const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byType(SpringSheet), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(_handle)).dy, closeTo(top, 0.5));
  });

  testWidgets('a slow drag down past half its height closes it',
      (tester) async {
    await _open(tester);
    final h = tester.getSize(find.byType(SpringSheet)).height;
    await tester.timedDrag(find.byKey(_handle), Offset(0, h * 0.6),
        const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byType(SpringSheet), findsNothing);
  });

  testWidgets('a short fast fling down closes it', (tester) async {
    await _open(tester);
    await tester.fling(find.byKey(_handle), const Offset(0, 80), 2000);
    await tester.pumpAndSettle();
    expect(find.byType(SpringSheet), findsNothing);
  });

  testWidgets('pulling the list down from its top drags the sheet',
      (tester) async {
    await _open(tester);
    final g = await tester.startGesture(tester.getCenter(find.text('item 2')));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(_offset(tester), greaterThan(40));
    await g.up();
    await tester.pumpAndSettle();
    expect(find.byType(SpringSheet), findsOneWidget, reason: 'slow and short');
    expect(_offset(tester), 0);

    await tester.fling(find.text('item 2'), const Offset(0, 120), 2500);
    await tester.pumpAndSettle();
    expect(find.byType(SpringSheet), findsNothing);
  });

  testWidgets('a sheet with no list drags from anywhere', (tester) async {
    await _open(tester, list: false);
    await tester.fling(find.text('short sheet'), const Offset(0, -300), 4000);
    await tester.pumpAndSettle();
    expect(find.text('short sheet'), findsOneWidget);
    await tester.fling(find.text('short sheet'), const Offset(0, 100), 2000);
    await tester.pumpAndSettle();
    expect(find.text('short sheet'), findsNothing);
  });
}
