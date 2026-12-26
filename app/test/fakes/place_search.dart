import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/map/data/place_search.dart';

const kIndiranagar = FoundPlace(
  name: 'Indiranagar',
  address: 'Bengaluru, Karnataka',
  at: (lat: 12.9719, lon: 77.6412),
  words: (spot: 'Indiranagar', district: 'Indiranagar', city: 'Bengaluru'),
);

/// The phone's map service: knows [places] by the start of their name.
class FakePlaceSearch implements PlaceSearch {
  FakePlaceSearch([this.places = const [kIndiranagar]]);

  List<FoundPlace> places;
  bool nothingNear = false;
  final asked = <String>[];
  final around = <({double lat, double lon})?>[];

  /// Thrown instead of an answer: what the phone does with no signal.
  Object? fail;

  /// A slow answer: held back until this completes.
  Completer<void>? hold;

  @override
  Future<FoundPlaces> find(String text,
      {({double lat, double lon})? near}) async {
    asked.add(text);
    around.add(near);
    await hold?.future;
    if (fail case final e?) throw e;
    final q = text.split(',').first.trim().toLowerCase();
    final hits = [
      for (final p in places)
        if (p.name.toLowerCase().startsWith(q)) p,
    ];
    return (places: hits, nothingNear: nothingNear && hits.isNotEmpty);
  }
}

/// Searches on the place page and takes the first place in the list.
Future<void> searchAndChoose(WidgetTester tester, String query) async {
  await searchPlace(tester, query);
  await tester.tap(find.byKey(const Key('place-choice-0')));
  await tester.pumpAndSettle();
}

Future<void> searchPlace(WidgetTester tester, String query) async {
  await tester.enterText(find.byKey(const Key('place-search')), query);
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
}
