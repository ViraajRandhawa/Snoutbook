import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/widgets/breed_field.dart';
import 'package:pawid/core/widgets/inset_group.dart';
import 'package:pawid/features/map/presentation/location_picker.dart';

import 'fakes/small_phone.dart';

const _area = 'Kalakshetra Colony';
const _city = 'Thiruvananthapuram';
const _name = 'Lakshmi Narasimhan Iyer';

Widget _page(Widget child) => MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20), child: child),
      ),
    );

void main() {
  // A phone of the usual size, with its text at the largest.
  void largeText(WidgetTester tester) {
    smallPhoneLargestText(tester);
    tester.view.physicalSize = const Size(390, 844);
  }

  testWidgets('the breed is whole at the largest text (sb52)', (tester) async {
    largeText(tester);
    await tester.pumpWidget(_page(BreedField(value: null, onChanged: (_) {})));
    expect(tester.takeException(), isNull);
    expectWhole(tester, 'Choose a breed');
  });

  testWidgets('a settings row shows its value whole at the largest text (sb52)',
      (tester) async {
    largeText(tester);
    await tester.pumpWidget(_page(InsetRow(
        label: 'Name', detail: _name, onTap: () {})));
    expect(tester.takeException(), isNull);
    expectWhole(tester, _name);
  });

  testWidgets('the place is not cut at the largest text (sb52)',
      (tester) async {
    largeText(tester);
    await tester.pumpWidget(_page(LocationRow(
      onTap: () {},
      areaLabel: _area,
      city: _city,
      cell: encodeGeohash(12.98, 80.26, precision: 8),
    )));
    expect(tester.takeException(), isNull);
    final p = tester.renderObject<RenderParagraph>(find.descendant(
        of: find.text('$_area, $_city'), matching: find.byType(RichText)));
    expect(p.didExceedMaxLines, isFalse);
  });

  testWidgets('at the usual text size the rows stay one line (sb52)',
      (tester) async {
    await tester.pumpWidget(_page(Column(children: [
      BreedField(value: null, onChanged: (_) {}),
      InsetRow(label: 'Name', detail: _name, onTap: () {}),
    ])));
    expect(tester.getCenter(find.text('Breed')).dy,
        tester.getCenter(find.text('Choose a breed')).dy);
    expect(tester.getCenter(find.text('Name')).dy,
        tester.getCenter(find.text(_name)).dy);
  });
}
