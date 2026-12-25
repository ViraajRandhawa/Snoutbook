import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsProperties;
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/theme/snout_tokens.dart';
import 'package:pawid/core/widgets/choice_field.dart';
import 'package:pawid/core/widgets/inset_group.dart';
import 'package:pawid/core/widgets/notebook/pencil.dart';
import 'package:pawid/core/widgets/notebook/pencil_input_border.dart';
import 'package:pawid/core/widgets/pencil_checkbox.dart';
import 'package:pawid/core/widgets/pencil_chip.dart';
import 'package:pawid/core/widgets/pencil_switch.dart';
import 'package:pawid/core/widgets/segmented_control.dart';
import 'package:pawid/core/widgets/toggle_row.dart';

import '../../fakes/bad_names.dart';

/// WCAG 2.x contrast, as in notebook_contrast_test.dart.
double _luminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// The [Semantics] widgets under [of] that set what [test] checks.
Finder _semantics(Finder of, bool Function(SemanticsProperties p) test) =>
    find.descendant(
      of: of,
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && test(w.properties),
      ),
    );

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  ThemeMode mode = ThemeMode.light,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildLightTheme(),
    darkTheme: buildDarkTheme(),
    themeMode: mode,
    home: Scaffold(body: Center(child: child)),
  ));
}

void main() {
  testWidgets('a segment is tapped over the full 44 pt (sb47)', (tester) async {
    final semantics = tester.ensureSemantics();
    var picked = 'a';
    await _pump(
        tester,
        SizedBox(
          width: 300,
          child: NotebookSegmented<String>(
            values: const ['a', 'b', 'c'],
            labels: const ['Yes', 'No', '?'],
            selected: picked,
            onChanged: (v) => picked = v,
          ),
        ));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    final box = tester.getRect(find.byType(NotebookSegmented<String>));
    await tester.tapAt(Offset(box.center.dx, box.top + 1));
    expect(picked, 'b');
    semantics.dispose();
  });

  testWidgets('a choice says which question it answers, and "?" is said as '
      'words', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(
        tester,
        Column(mainAxisSize: MainAxisSize.min, children: [
          for (final label in ['Ear notch', 'Collar'])
            ChoiceField(
              label: label,
              value: 'yes',
              options: const {'yes': 'Yes', 'no': 'No', 'unsure': '?'},
              onChanged: (_) {},
            ),
        ]));
    expect(badNames(tester), isEmpty);
    // The word on screen comes first: that is what Voice Control goes by.
    expect(find.bySemanticsLabel('Yes, Collar'), findsOneWidget);
    expect(find.bySemanticsLabel('Not sure, Ear notch'), findsOneWidget);
    semantics.dispose();
  });

  // The theme loads its fonts through the binding, even outside a widget test.
  TestWidgetsFlutterBinding.ensureInitialized();
  group('contrast (R9-10)', () {
    for (final t in [SnoutTokens.light, SnoutTokens.dark]) {
      test('${t.brightness.name}: selected chip text is light on the ink', () {
        expect(_contrast(t.onInk, t.ink), greaterThanOrEqualTo(4.5));
        // LIGHT text, as Vortex asked: lighter than the fill in day mode.
        if (t.brightness == Brightness.light) {
          expect(_luminance(t.onInk), greaterThan(_luminance(t.ink)));
        }
      });

      test('${t.brightness.name}: primary button text on the highlighter', () {
        expect(
          _contrast(t.onHighlighter, t.highlighter),
          greaterThanOrEqualTo(4.5),
        );
      });

      test('${t.brightness.name}: the switch tick shows on the mint (3:1)', () {
        expect(
          _contrast(const Color(0xFF1E2944), t.mint),
          greaterThanOrEqualTo(3),
        );
      });
    }
  });

  group('theme', () {
    for (final build in [buildLightTheme, buildDarkTheme]) {
      final theme = build();
      final t = theme.extension<SnoutTokens>() ??
          SnoutTokens.of(theme.brightness);
      final name = theme.brightness.name;

      test('$name: primary is the highlighter in a pencil edge', () {
        final style = theme.filledButtonTheme.style!;
        expect(style.backgroundColor!.resolve({}), t.highlighter);
        expect(style.foregroundColor!.resolve({}), t.onHighlighter);
        expect(style.shape!.resolve({}), isA<PencilRRectBorder>());
        expect(style.side!.resolve({})!.color, t.ink);
        expect(style.side!.resolve({WidgetState.disabled})!.color, t.rule);
      });

      test('$name: secondary is only a pencil loop', () {
        final style = theme.outlinedButtonTheme.style!;
        expect(style.shape!.resolve({}), isA<PencilRRectBorder>());
        expect(style.side!.resolve({})!.color, t.ink);
      });

      test('$name: selected chips are ink with light text', () {
        final chip = theme.chipTheme;
        expect(chip.shape, isA<PencilRRectBorder>());
        expect(chip.color!.resolve({WidgetState.selected}), t.ink);
        expect(chip.color!.resolve({}), Colors.transparent);
        // The colour, not the style: a chip resolves nothing else (what it
        // draws is chip_label_test.dart).
        final label = chip.labelStyle!.color! as WidgetStateColor;
        expect(label.resolve({WidgetState.selected}), t.onInk);
        expect(label.resolve({}), t.ink);
        expect(chip.checkmarkColor, t.onInk);
        expect(chip.showCheckmark, isTrue);
      });

      test('$name: fields are a pencil line, ink when focused', () {
        final d = theme.inputDecorationTheme;
        expect(d.filled, isFalse);
        expect(d.enabledBorder, isA<PencilUnderlineInputBorder>());
        expect(d.focusedBorder!.borderSide.color, t.ink);
        expect(d.errorBorder!.borderSide.color, t.tomatoInk);
      });
    }
  });

  group('Pencil paths', () {
    test('every glyph draws, the same way for one seed', () {
      const box = Rect.fromLTWH(0, 0, 24, 24);
      for (final g in PencilGlyph.values) {
        final a = Pencil.glyph(g, box, seed: 'x').getBounds();
        final b = Pencil.glyph(g, box, seed: 'x').getBounds();
        expect(a.isEmpty, isFalse, reason: g.name);
        expect(a, b, reason: g.name);
        expect(box.inflate(4).contains(a.topLeft), isTrue, reason: g.name);
        expect(box.inflate(4).contains(a.bottomRight), isTrue, reason: g.name);
      }
    });

    test('a loop stays near its box and a band fills its size', () {
      const r = Rect.fromLTWH(10, 10, 200, 50);
      final loop = Pencil.loop(r, radius: 12, seed: 's').getBounds();
      expect(r.inflate(6).contains(loop.topLeft), isTrue);
      expect(r.inflate(6).contains(loop.bottomRight), isTrue);
      expect(loop.width, greaterThan(190));
      final band = Pencil.band(const Size(120, 30), seed: 's').getBounds();
      expect(band.width, greaterThan(110));
      expect(band.height, greaterThan(20));
    });

    test('borders compare by value', () {
      expect(
        const PencilRRectBorder(radius: 12, seed: 'btn'),
        const PencilRRectBorder(radius: 12, seed: 'btn'),
      );
      expect(
        const PencilUnderlineInputBorder(seed: 'a'),
        isNot(const PencilUnderlineInputBorder(seed: 'b')),
      );
    });
  });

  group('PencilChip', () {
    testWidgets('a tap selects it; selected shows a tick and says so',
        (tester) async {
      var on = false;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, set) => PencilChip(
            'Brown',
            selected: on,
            onSelected: (v) => set(() => on = v),
          ),
        ),
      );
      expect(find.byType(PencilGlyphIcon), findsNothing);
      expect(tester.getSize(find.byType(PencilChip)).height, 44);
      await tester.tap(find.text('Brown'));
      await tester.pump();
      expect(on, isTrue);
      expect(find.byType(PencilGlyphIcon), findsOneWidget);
      expect(
        _semantics(
          find.byType(PencilChip),
          (p) => p.label == 'Brown' && p.selected == true && p.button == true,
        ),
        findsOneWidget,
      );
      final text = tester.widget<Text>(find.text('Brown'));
      expect(text.style!.color, SnoutTokens.light.onInk);
    });

    testWidgets('with no onSelected it is disabled', (tester) async {
      await _pump(
        tester,
        const PencilChip('Black', selected: false, onSelected: null),
      );
      await tester.tap(find.text('Black'));
      await tester.pump();
      expect(
        _semantics(find.byType(PencilChip), (p) => p.enabled == false),
        findsOneWidget,
      );
    });

    testWidgets('the themed FilterChip paints in both themes', (tester) async {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        await _pump(
          tester,
          Wrap(children: [
            FilterChip(label: const Text('A'), selected: true, onSelected: (_) {}),
            FilterChip(label: const Text('B'), selected: false, onSelected: (_) {}),
          ]),
          mode: mode,
        );
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('PencilSwitch', () {
    testWidgets('toggles on tap, with a 44 pt target and toggled semantics',
        (tester) async {
      var on = false;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, set) => PencilSwitch(
            value: on,
            onChanged: (v) => set(() => on = v),
          ),
        ),
      );
      final size = tester.getSize(find.byType(PencilSwitch));
      expect(size.height, greaterThanOrEqualTo(44));
      expect(size.width, greaterThanOrEqualTo(51));
      await tester.tap(find.byType(PencilSwitch));
      await tester.pumpAndSettle();
      expect(on, isTrue);
      expect(
        _semantics(find.byType(PencilSwitch), (p) => p.toggled == true),
        findsOneWidget,
      );
      await tester.tap(find.byType(PencilSwitch));
      await tester.pumpAndSettle();
      expect(on, isFalse);
    });

    testWidgets('disabled ignores taps', (tester) async {
      await _pump(
        tester,
        const PencilSwitch(value: true, onChanged: null),
      );
      await tester.tap(find.byType(PencilSwitch));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        _semantics(find.byType(PencilSwitch), (p) => p.enabled == false),
        findsOneWidget,
      );
    });

    testWidgets('a ToggleRow toggles from its label too', (tester) async {
      var on = true;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, set) => ToggleRow(
            label: 'Show on the map',
            value: on,
            onChanged: (v) => set(() => on = v),
            switchKey: const Key('sw'),
          ),
        ),
      );
      await tester.tap(find.text('Show on the map'));
      await tester.pumpAndSettle();
      expect(on, isFalse);
      expect(tester.widget<PencilSwitch>(find.byKey(const Key('sw'))).value,
          isFalse);
    });
  });

  testWidgets('InsetGroup draws a pencil rule between rows', (tester) async {
    await _pump(
      tester,
      InsetGroup(
        header: 'Account',
        children: [
          InsetRow(label: 'One', onTap: () {}),
          InsetRow(label: 'Two', onTap: () {}),
          const InsetRow(label: 'Three'),
        ],
      ),
    );
    expect(find.byType(PencilSeparator), findsNWidgets(2));
    expect(find.byType(PencilGlyphIcon), findsNWidgets(2), reason: 'chevrons');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a themed TextField and buttons paint in pencil', (tester) async {
    await _pump(
      tester,
      Column(mainAxisSize: MainAxisSize.min, children: [
        const TextField(decoration: InputDecoration(labelText: 'Name')),
        FilledButton(onPressed: () {}, child: const Text('Save')),
        const FilledButton(onPressed: null, child: Text('Off')),
        OutlinedButton(onPressed: () {}, child: const Text('Later')),
      ]),
    );
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a disabled primary button is faint with a light pencil edge',
      (tester) async {
    await _pump(
      tester,
      Column(mainAxisSize: MainAxisSize.min, children: [
        FilledButton(onPressed: () {}, child: const Text('Save')),
        const FilledButton(onPressed: null, child: Text('Off')),
      ]),
    );
    Material material(String label) => tester.widget<Material>(
          find.descendant(
            of: find.widgetWithText(FilledButton, label),
            matching: find.byType(Material),
          ),
        );
    const t = SnoutTokens.light;
    final on = material('Save'), off = material('Off');
    expect(on.color, t.highlighter);
    expect((on.shape! as OutlinedBorder).side.color, t.ink);
    // Disabled: Flutter's faint fill, not the highlighter, in a t.rule edge.
    expect(off.color, isNot(t.highlighter));
    expect(off.color!.a, lessThan(0.2));
    expect(off.shape, isA<PencilRRectBorder>());
    expect((off.shape! as OutlinedBorder).side.color, t.rule);
    await tester.tap(find.text('Off'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  group('PencilCheckRow (age gate)', () {
    testWidgets('a tap on the words ticks it with a drawn tick',
        (tester) async {
      var on = false;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, set) => PencilCheckRow(
            value: on,
            label: 'I am 18 or older',
            onChanged: (v) => set(() => on = v),
          ),
        ),
      );
      expect(find.byType(PencilGlyphIcon), findsNothing);
      expect(
        tester.getSize(find.byType(PencilCheckRow)).height,
        greaterThanOrEqualTo(44),
      );
      await tester.tap(find.text('I am 18 or older'));
      await tester.pump();
      expect(on, isTrue);
      expect(find.byType(PencilGlyphIcon), findsOneWidget);
      expect(
        _semantics(
          find.byType(PencilCheckRow),
          (p) => p.checked == true && p.label == 'I am 18 or older',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('I am 18 or older'));
      await tester.pump();
      expect(on, isFalse);
    });

    testWidgets('with no onChanged it stays as it is', (tester) async {
      await _pump(
        tester,
        const PencilCheckRow(value: false, label: 'Age', onChanged: null),
      );
      await tester.tap(find.text('Age'));
      await tester.pump();
      expect(find.byType(PencilGlyphIcon), findsNothing);
      expect(
        _semantics(find.byType(PencilCheckRow), (p) => p.enabled == false),
        findsOneWidget,
      );
    });

    testWidgets('a link keeps its words under a pencil underline',
        (tester) async {
      await _pump(
        tester,
        TextButton(
          onPressed: () {},
          child: const PencilUnderline(seed: 't', child: Text('Terms')),
        ),
      );
      expect(find.text('Terms'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
