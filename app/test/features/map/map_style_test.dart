import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/snout_tokens.dart';
import 'package:pawid/features/map/presentation/map_style.dart';

void main() {
  List<Map<String, Object?>> layers(SnoutTokens t) =>
      (notebookMapStyle(t)['layers']! as List).cast<Map<String, Object?>>();

  test('the map draws no country or state borders (ADR-0023)', () {
    for (final t in [SnoutTokens.light, SnoutTokens.dark]) {
      for (final layer in layers(t)) {
        expect(layer['source-layer'], isNot('boundary'), reason: '${layer['id']}');
        expect('${layer['id']}', isNot(contains('boundary')));
      }
      final places = layers(t).firstWhere((l) => l['id'] == 'place-name');
      final shown = jsonEncode(places['filter']);
      expect(shown, isNot(contains('country')));
      expect(shown, isNot(contains('state')));
    }
  });

  test('uses OpenFreeMap with the credit OpenStreetMap requires', () {
    final style = notebookMapStyle(SnoutTokens.light);
    final source = (style['sources']! as Map)['openmaptiles'] as Map;
    expect(source['url'], kMapTilesUrl);
    expect(source['attribution'],
        contains('https://www.openstreetmap.org/copyright'));
    expect(kMapAttribution, contains('© OpenStreetMap contributors'));
    expect(kMapAttribution, contains('© OpenMapTiles'));
    expect(kMapAttribution, contains('OpenFreeMap'));
  });

  test('is painted from the tokens, so light and dark differ', () {
    String ground(SnoutTokens t) =>
        (layers(t).first['paint']! as Map)['background-color'] as String;
    expect(ground(SnoutTokens.light), css(SnoutTokens.light.paper));
    expect(ground(SnoutTokens.dark), css(SnoutTokens.dark.paper));
    expect(ground(SnoutTokens.light), isNot(ground(SnoutTokens.dark)));
  });

  test('the style is valid JSON', () {
    expect(() => jsonEncode(notebookMapStyle(SnoutTokens.dark)), returnsNormally);
  });

  test('css writes rgba', () {
    expect(css(const Color(0xFF1E2944)), 'rgba(30, 41, 68, 1.000)');
    expect(css(const Color(0xFF1E2944), 0.5), 'rgba(30, 41, 68, 0.500)');
  });
}
