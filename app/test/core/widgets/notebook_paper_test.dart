import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/theme/snout_tokens.dart';
import 'package:pawid/core/widgets/notebook/notebook_paper.dart';
import 'package:pawid/core/widgets/spring_sheet.dart';

// R9-1: the grid paper reaches pushed pages and sheets by itself. The app-wide
// walk over the routes is in widget_test.dart ('the grid paper (R9-1)').

const _shot = Key('shot');

Future<int> _gridPixels(WidgetTester tester, Color grid, Rect band) async {
  final boundary =
      tester.renderObject(find.byKey(_shot)) as RenderRepaintBoundary;
  final captured = await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData();
    final width = image.width;
    image.dispose();
    return (bytes!, width);
  });
  final (bytes, width) = captured!;
  final argb = grid.toARGB32();
  final r = (argb >> 16) & 0xFF, g = (argb >> 8) & 0xFF, b = argb & 0xFF;
  var n = 0;
  for (var y = band.top.toInt(); y < band.bottom.toInt(); y++) {
    for (var x = band.left.toInt(); x < band.right.toInt(); x++) {
      final i = (y * width + x) * 4;
      if ((bytes.getUint8(i) - r).abs() <= 3 &&
          (bytes.getUint8(i + 1) - g).abs() <= 3 &&
          (bytes.getUint8(i + 2) - b).abs() <= 3) {
        n++;
      }
    }
  }
  return n;
}

Widget _app(Brightness brightness, Widget home) => RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        theme: brightness == Brightness.light
            ? buildLightTheme()
            : buildDarkTheme(),
        // No NotebookPaper behind the navigator here: whatever grid shows
        // comes from the page route or the sheet itself.
        home: home,
      ),
    );

void main() {
  test('every page route goes through the grid-paper transition', () {
    for (final theme in [buildLightTheme(), buildDarkTheme()]) {
      final builders = theme.pageTransitionsTheme.builders;
      expect(builders[TargetPlatform.iOS], isA<NotebookPageTransitionsBuilder>());
      expect(
        builders[TargetPlatform.android],
        isA<NotebookPageTransitionsBuilder>(),
      );
      expect(theme.scaffoldBackgroundColor, Colors.transparent);
    }
  });

  for (final brightness in Brightness.values) {
    final tokens = SnoutTokens.of(brightness);

    testWidgets('a pushed page sits on its own grid (${brightness.name})',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          brightness,
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(title: const Text('Pushed')),
                        body: const SizedBox.expand(),
                      ),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Pushed'), findsOneWidget);
      // The whole page, app bar included (clear until content scrolls under).
      expect(
        await _gridPixels(tester, tokens.grid, const Rect.fromLTRB(0, 0, 400, 800)),
        greaterThan(5000),
      );
      // Not the page beneath showing through: it is covered.
      expect(find.text('Open').hitTestable(), findsNothing);
    });

    testWidgets('a spring sheet is grid paper (${brightness.name})',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          brightness,
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showSpringSheet<void>(
                    context: context,
                    heightFactor: 0.5,
                    builder: (_, scroll) => ListView(
                      controller: scroll,
                      children: const [Text('In the sheet')],
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final sheet = tester.getRect(find.byType(SpringSheet));
      expect(sheet.height, greaterThan(300));
      expect(await _gridPixels(tester, tokens.grid, sheet), greaterThan(3000));
    });
  }
}
