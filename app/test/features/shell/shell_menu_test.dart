import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/theme/snout_tokens.dart';
import 'package:pawid/core/widgets/notebook/highlighter.dart';
import 'package:pawid/features/shell/presentation/main_shell.dart';
import 'package:pawid/features/shell/presentation/shell_menu.dart';

import '../../fakes/dead_buttons.dart';

Future<List<int>> _pump(WidgetTester tester, {required int current}) async {
  final taps = <int>[];
  await tester.pumpWidget(MaterialApp(
    theme: buildLightTheme(),
    home: Scaffold(
      body: const SizedBox.shrink(),
      bottomNavigationBar: ShellMenu(currentIndex: current, onSelect: taps.add),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 400));
  return taps;
}

Future<List<int>> _pumpLarge(WidgetTester tester,
    {double width = 390, double scale = 3.1}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(width, 700);
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  return _pump(tester, current: ShellTab.scan);
}

void main() {
  for (final width in [320.0, 390.0]) {
    for (final scale in [1.0, 1.35, 3.1]) {
      testWidgets(
          'at $width wide and ${scale}x every label is whole and apart (sb52)',
          (tester) async {
        await _pumpLarge(tester, width: width, scale: scale);
        expect(tester.takeException(), isNull);
        final bar = tester.getRect(find.byType(ShellMenu));
        final labels = [
          for (final l in ['NEAR YOU', 'MY DOGS', 'SCAN', 'ADD DOG', 'YOU'])
            tester.getRect(find.text(l)),
        ];
        for (final r in labels) {
          expect(r.left, greaterThanOrEqualTo(bar.left));
          expect(r.right, lessThanOrEqualTo(bar.right));
          expect(r.bottom, lessThanOrEqualTo(bar.bottom));
        }
        for (var i = 1; i < labels.length; i++) {
          expect(labels[i].left - labels[i - 1].right, greaterThanOrEqualTo(3));
        }
      });
    }
  }

  testWidgets('large text: holding a tab shows it large, letting go opens it '
      '(sb52)', (tester) async {
    final taps = await _pumpLarge(tester);
    tester.takeException();
    final small = tester.getSize(find.text('YOU')).height;
    for (final (label, name, branch) in [
      ('YOU', 'You', ShellTab.you),
      ('SCAN', 'Scan', ShellTab.scan),
    ]) {
      taps.clear();
      final finger = await tester.startGesture(tester.getCenter(find.text(label)));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(find.text(name), findsOneWidget);
      expect(tester.getSize(find.text(name)).height, greaterThan(small * 2));
      expect(taps, isEmpty);
      await finger.up();
      await tester.pump();
      expect(find.text(name), findsNothing);
      expect(taps, [branch]);
    }
  });

  testWidgets('large text: sliding off a held tab opens nothing (sb52)',
      (tester) async {
    final taps = await _pumpLarge(tester);
    tester.takeException();
    final finger = await tester.startGesture(tester.getCenter(find.text('YOU')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.text('You'), findsOneWidget);
    await finger.moveBy(const Offset(0, -300));
    await finger.up();
    await tester.pump();
    expect(find.text('You'), findsNothing);
    expect(taps, isEmpty);
  });

  testWidgets('ordinary text: holding a tab shows nothing extra (sb52)',
      (tester) async {
    await _pumpLarge(tester, scale: 1);
    final finger = await tester.startGesture(tester.getCenter(find.text('YOU')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.text('You'), findsNothing);
    await finger.up();
    await tester.pump();
  });

  testWidgets('a screen reader can press every tab', (tester) async {
    final semantics = tester.ensureSemantics();
    final taps = await _pump(tester, current: ShellTab.you);
    expect(deadButtons(tester), isEmpty);
    for (final l in ['Near you', 'My dogs', 'Scan', 'Add dog']) {
      tester.semantics.tap(find.semantics.byLabel(l));
    }
    expect(taps, [ShellTab.map, ShellTab.myDogs, ShellTab.scan, ShellTab.addDog]);
    semantics.dispose();
  });

  testWidgets('left to right: Near you, My dogs, Scan, Add dog, You',
      (tester) async {
    await _pump(tester, current: ShellTab.scan);
    final xs = [
      for (final l in ['NEAR YOU', 'MY DOGS', 'SCAN', 'ADD DOG', 'YOU'])
        tester.getCenter(find.text(l)).dx,
    ];
    for (var i = 1; i < xs.length; i++) {
      expect(xs[i], greaterThan(xs[i - 1]), reason: 'position $i');
    }
    // Scan is the centre slot.
    final width = tester.getSize(find.byType(ShellMenu)).width;
    expect(xs[2], closeTo(width / 2, 1));
  });

  testWidgets('each slot selects its own branch, not its position',
      (tester) async {
    final taps = await _pump(tester, current: ShellTab.scan);
    for (final l in ['NEAR YOU', 'MY DOGS', 'SCAN', 'ADD DOG', 'YOU']) {
      await tester.tap(find.text(l));
    }
    expect(taps, [
      ShellTab.map,
      ShellTab.myDogs,
      ShellTab.scan,
      ShellTab.addDog,
      ShellTab.you,
    ]);
  });

  testWidgets('the active branch is the one marked, wherever it sits',
      (tester) async {
    await _pump(tester, current: ShellTab.map);
    final selected = tester
        .widgetList<Semantics>(find.byType(Semantics))
        .where((s) => s.properties.selected == true)
        .map((s) => s.properties.label)
        .toList();
    expect(selected, ['Near you']);
  });

  testWidgets('Scan is a bigger circle raised above the bar, still a full '
      'tap target', (tester) async {
    await _pump(tester, current: ShellTab.scan);
    final bar = tester.getRect(find.byType(ShellMenu));
    final circle = tester.getRect(find
        .descendant(
          of: find.byKey(const Key('menu-scan')),
          matching: find.byType(Container),
        )
        .first);
    expect(circle.width, ShellMenu.scanDiameter);
    expect(circle.top, lessThan(bar.top));
    final slot = tester.getSize(find.byKey(const Key('menu-scan')));
    expect(slot.width, greaterThanOrEqualTo(48));
    expect(slot.height, greaterThanOrEqualTo(48));
    // Tapping the circle's lower half (inside the bar) selects Scan.
    final taps = <int>[];
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: const SizedBox.shrink(),
        bottomNavigationBar:
            ShellMenu(currentIndex: ShellTab.map, onSelect: taps.add),
      ),
    ));
    await tester.tapAt(circle.center + const Offset(0, 8));
    expect(taps, [ShellTab.scan]);
  });

  testWidgets('holds at 1.5x text size', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      builder: (context, app) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.5)),
        child: app!,
      ),
      home: Scaffold(
        body: const SizedBox.shrink(),
        bottomNavigationBar:
            ShellMenu(currentIndex: ShellTab.scan, onSelect: (_) {}),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('SCAN'), findsOneWidget);
  });

  testWidgets('the top line stops at the Scan circle', (tester) async {
    await _pump(tester, current: ShellTab.myDogs);
    final menu = tester.getRect(find.byType(ShellMenu));
    final keep = MenuRulePainter.keep(menu.size);
    final mid = menu.width / 2;
    const r = ShellMenu.scanDiameter / 2;
    for (var dx = -r + 4; dx <= r - 4; dx += 2) {
      expect(keep.contains(Offset(mid + dx, 0)), isFalse, reason: 'dx $dx');
    }
    expect(keep.contains(const Offset(10, 0)), isTrue);
    expect(keep.contains(Offset(mid - r - 6, 0)), isTrue);
    expect(keep.contains(Offset(mid + r + 6, 0)), isTrue);
    // The cut-out is where the circle really is.
    final icon = tester.getCenter(find.descendant(
        of: find.byKey(const Key('menu-scan')), matching: find.byType(Icon)));
    expect(icon.dx, closeTo(mid, 1));
    expect(icon.dy - menu.top, closeTo(r - ShellMenu.scanRaise, 1));
  });

  for (final t in [SnoutTokens.light, SnoutTokens.dark]) {
    testWidgets('the tab you are on: ink words on the marker '
        '(${t.brightness.name}, sb52)', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: t.brightness == Brightness.dark
            ? buildDarkTheme()
            : buildLightTheme(),
        home: Scaffold(
          bottomNavigationBar:
              ShellMenu(currentIndex: ShellTab.scan, onSelect: (_) {}),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.text('SCAN')).style!.color, t.ink);
      expect(
          find.ancestor(
              of: find.text('SCAN'), matching: find.byType(HighlighterSwipe)),
          paints..path(color: t.marker));
    });
  }
}
