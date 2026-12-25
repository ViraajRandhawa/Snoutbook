import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/features/map/presentation/dog_sheet.dart';

import '../../fakes/spoken.dart';

const _long = 'Sreenivasaraghavan Lakshminarayanan Iyer';

Widget _sheet(String name, {double textScale = 1, Widget? action}) => MaterialApp(
      theme: buildLightTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: DogSheet(
          dogId: 'd1',
          name: name,
          action: action,
          onClose: () {},
          bodyBuilder: (id, controller) => ListView(
              controller: controller, children: const [Text('body')]),
        ),
      ),
    );

void main() {
  final name = find.byKey(const Key('dog-sheet-name'));
  final open = find.byKey(const Key('dog-sheet-open'));

  for (final scale in [1.0, 1.5]) {
    testWidgets(
        'a 40-character name shows whole in the sheet header at ${scale}x',
        (tester) async {
      // An iPhone's width (R9-3: names are never cut).
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      expect(_long.length, 40);
      await tester.pumpWidget(_sheet(_long, textScale: scale));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.text(_long), findsOneWidget,
          reason: 'never "Sreenivasaraghavan La..."');
      final text = tester.widget<Text>(name);
      expect(text.maxLines, isNull);
      expect(text.overflow, isNull);
      // Wrapped, not clipped, and the link moved under it.
      final para = tester.renderObject<RenderBox>(name);
      final line = tester.renderObject<RenderBox>(find.text('Open full profile'));
      expect(para.size.height, greaterThan(line.size.height * 1.5));
      expect(para.size.height,
          closeTo(para.getMinIntrinsicHeight(para.size.width), 0.5));
      expect(tester.getTopLeft(open).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(name).dy - 1));
      expect(find.byTooltip('Close'), findsOneWidget);
    });
  }

  testWidgets('a short name keeps one row: name, link, close', (tester) async {
    await tester.pumpWidget(_sheet('Moti'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(open).dy,
        closeTo(tester.getCenter(name).dy, 2));
    expect(tester.getCenter(find.byTooltip('Close')).dy,
        closeTo(tester.getCenter(name).dy, 2));
  });

  testWidgets('the name is a heading, read before a note under it (sb52)',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_sheet('Moti', action: const Text('A note')));
    await tester.pumpAndSettle();
    expect(headings(tester), ['Moti']);
    expect(spoken(tester).take(3), ['Moti', 'Open full profile', 'A note']);
    semantics.dispose();
  });

  // 200 % and the largest size an iPhone has.
  for (final scale in [2.0, 3.1]) {
    testWidgets(
        'a small phone at ${scale}x: the end of the dog can be reached (sb47)',
        (tester) async {
      // What the map leaves of a 320x568 screen.
      tester.view.physicalSize = const Size(320, 430);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: DogSheet(
            dogId: 'd1',
            name: 'Moti',
            action: TextButton(
                onPressed: () {}, child: const Text('Add to dog walk')),
            onClose: () {},
            bodyBuilder: (id, controller) => ListView(
              controller: controller,
              children: [
                for (var i = 0; i < 20; i++) SizedBox(height: 40, child: Text('$i')),
                const SizedBox(key: Key('end'), height: 10),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Open all the way, then to the end of the list.
      await tester.fling(open, const Offset(0, -200), 2000);
      await tester.pumpAndSettle();
      final list = tester.state<ScrollableState>(find.descendant(
          of: find.byType(ListView), matching: find.byType(Scrollable)));
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(const Key('end'))).bottom,
          lessThanOrEqualTo(430));
    });
  }
}
