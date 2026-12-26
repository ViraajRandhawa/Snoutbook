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

  testWidgets('Android 14 enlarges small text more than large text: the rows '
      'still make room (sb52)', (tester) async {
    await tester.pumpWidget(_page(Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const _AndroidLargest()),
        child: BreedField(value: null, onChanged: (_) {}),
      ),
    )));
    expect(tester.getTopLeft(find.text('Choose a breed')).dy,
        greaterThan(tester.getTopLeft(find.text('Breed')).dy));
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

/// Android 14 and later at 200 %: twice as large up to 20, then less and less,
/// and 100 stays 100.
class _AndroidLargest extends TextScaler {
  const _AndroidLargest();

  @override
  double scale(double fontSize) => fontSize <= 20
      ? fontSize * 2
      : fontSize >= 100
          ? fontSize
          : 40 + (fontSize - 20) * 0.75;

  @override
  double get textScaleFactor => 2;
}
