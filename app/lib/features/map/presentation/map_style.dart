import 'dart:ui' show Color;

import '../../../core/theme/snout_tokens.dart';

/// OpenFreeMap's vector tiles: OpenStreetMap data, no API key, no billing
/// ([ADR-0023] § 1).
const kMapTilesUrl = 'https://tiles.openfreemap.org/planet';
const kMapGlyphsUrl =
    'https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf';

/// Shown on the map at all times; OpenStreetMap's licence (ODbL) and
/// OpenMapTiles' schema licence require it.
const kMapAttribution =
    '© OpenStreetMap contributors · © OpenMapTiles · OpenFreeMap';

/// The same credit with links, for MapLibre's (i) button. Set on the source so
/// it doesn't depend on what the tile server's TileJSON says.
const kMapAttributionHtml =
    '<a href="https://www.openstreetmap.org/copyright">© OpenStreetMap '
    'contributors</a> <a href="https://www.openmaptiles.org/">© OpenMapTiles'
    '</a> <a href="https://openfreemap.org">OpenFreeMap</a>';

/// The map's style, painted in the notebook tokens: paper ground, pencil
/// roads, ink labels.
///
/// Built here rather than fetched, so the look ships with the app and follows
/// light and dark. It has **no boundary layers**: the app never draws a country
/// or state border, disputed or not. `map_style_test.dart` holds that.
Map<String, Object?> notebookMapStyle(SnoutTokens t) {
  final name = [
    'coalesce',
    ['get', 'name_en'],
    ['get', 'name:latin'],
    ['get', 'name'],
  ];
  const lines = ['LineString', 'MultiLineString'];
  const polygons = ['Polygon', 'MultiPolygon'];
  List<Object> geometry(List<String> types) =>
      ['match', ['geometry-type'], types, true, false];
  List<Object> roadClass(List<String> classes) => [
        'all',
        geometry(lines),
        ['match', ['get', 'class'], classes, true, false],
      ];
  List<Object> byZoom(List<num> stops, {double base = 1.4}) => [
        'interpolate',
        ['exponential', base],
        ['zoom'],
        ...stops,
      ];

  return {
    'version': 8,
    'name': 'Snoutbook notebook',
    'sources': {
      'openmaptiles': {
        'type': 'vector',
        'url': kMapTilesUrl,
        'attribution': kMapAttributionHtml,
      },
    },
    'glyphs': kMapGlyphsUrl,
    'layers': [
      {
        'id': 'paper',
        'type': 'background',
        'paint': {'background-color': css(t.paper)},
      },
      {
        'id': 'park',
        'type': 'fill',
        'source': 'openmaptiles',
        'source-layer': 'park',
        'filter': geometry(polygons),
        'paint': {'fill-color': css(t.greenInk, 0.10)},
      },
      {
        'id': 'wood',
        'type': 'fill',
        'source': 'openmaptiles',
        'source-layer': 'landcover',
        'filter': [
          'match',
          ['get', 'class'],
          ['wood', 'grass'],
          true,
          false,
        ],
        'paint': {'fill-color': css(t.greenInk, 0.07)},
      },
      {
        'id': 'water',
        'type': 'fill',
        'source': 'openmaptiles',
        'source-layer': 'water',
        'filter': [
          'all',
          geometry(polygons),
          ['!=', ['get', 'brunnel'], 'tunnel'],
        ],
        'paint': {'fill-color': css(t.ink, 0.12)},
      },
      {
        'id': 'waterway',
        'type': 'line',
        'source': 'openmaptiles',
        'source-layer': 'waterway',
        'filter': geometry(lines),
        'paint': {
          'line-color': css(t.ink, 0.18),
          'line-width': byZoom([10, 0.5, 18, 3]),
        },
      },
      {
        'id': 'building',
        'type': 'fill',
        'source': 'openmaptiles',
        'source-layer': 'building',
        'minzoom': 14,
        'paint': {
          'fill-color': css(t.grid),
          'fill-outline-color': css(t.faint),
        },
      },
      {
        'id': 'path',
        'type': 'line',
        'source': 'openmaptiles',
        'source-layer': 'transportation',
        'minzoom': 15,
        'filter': roadClass(['path']),
        'paint': {
          'line-color': css(t.faint),
          'line-dasharray': [2, 2],
          'line-width': byZoom([15, 0.8, 20, 2]),
        },
      },
      {
        'id': 'rail',
        'type': 'line',
        'source': 'openmaptiles',
        'source-layer': 'transportation',
        'minzoom': 11,
        'filter': roadClass(['rail', 'transit']),
        'paint': {
          'line-color': css(t.inkMuted, 0.5),
          'line-dasharray': [3, 3],
          'line-width': byZoom([11, 0.6, 18, 1.6]),
        },
      },
      {
        'id': 'road-minor',
        'type': 'line',
        'source': 'openmaptiles',
        'source-layer': 'transportation',
        'minzoom': 12,
        'filter': roadClass(['minor', 'service', 'track']),
        'layout': {'line-cap': 'round', 'line-join': 'round'},
        'paint': {
          'line-color': css(t.faint),
          'line-width': byZoom([12, 0.6, 20, 14], base: 1.55),
        },
      },
      {
        'id': 'road-major',
        'type': 'line',
        'source': 'openmaptiles',
        'source-layer': 'transportation',
        'minzoom': 8,
        'filter': roadClass(
          ['primary', 'secondary', 'tertiary', 'trunk', 'motorway'],
        ),
        'layout': {'line-cap': 'round', 'line-join': 'round'},
        'paint': {
          'line-color': css(t.inkMuted, 0.45),
          'line-width': byZoom([8, 0.6, 20, 18], base: 1.4),
        },
      },
      {
        'id': 'road-name',
        'type': 'symbol',
        'source': 'openmaptiles',
        'source-layer': 'transportation_name',
        'minzoom': 14,
        'layout': {
          'symbol-placement': 'line',
          'text-field': name,
          'text-font': ['Noto Sans Regular'],
          'text-size': 11,
          'text-rotation-alignment': 'map',
        },
        'paint': {
          'text-color': css(t.inkMuted),
          'text-halo-color': css(t.paper),
          'text-halo-width': 1.5,
        },
      },
      {
        'id': 'water-name',
        'type': 'symbol',
        'source': 'openmaptiles',
        'source-layer': 'water_name',
        'filter': geometry(['Point', 'MultiPoint']),
        'layout': {
          'text-field': name,
          'text-font': ['Noto Sans Italic'],
          'text-size': 12,
        },
        'paint': {
          'text-color': css(t.inkMuted),
          'text-halo-color': css(t.paper),
          'text-halo-width': 1.5,
        },
      },
      {
        'id': 'place-name',
        'type': 'symbol',
        'source': 'openmaptiles',
        'source-layer': 'place',
        // Neighbourhoods up to cities. Countries and states are left out,
        // like their borders.
        'filter': [
          'match',
          ['get', 'class'],
          ['city', 'town', 'village', 'suburb', 'neighbourhood', 'quarter'],
          true,
          false,
        ],
        'layout': {
          'text-field': name,
          'text-font': ['Noto Sans Bold'],
          'text-size': [
            'match',
            ['get', 'class'],
            'city',
            16,
            'town',
            14,
            12,
          ],
          'text-transform': 'uppercase',
          'text-letter-spacing': 0.08,
          'text-max-width': 8,
        },
        'paint': {
          'text-color': css(t.ink),
          'text-halo-color': css(t.paper),
          'text-halo-width': 2,
        },
      },
    ],
  };
}

/// A token as a style-spec colour string.
String css(Color c, [double? opacity]) {
  final v = c.toARGB32();
  final a = opacity ?? ((v >> 24) & 0xff) / 255;
  return 'rgba(${(v >> 16) & 0xff}, ${(v >> 8) & 0xff}, ${v & 0xff}, '
      '${a.toStringAsFixed(3)})';
}
