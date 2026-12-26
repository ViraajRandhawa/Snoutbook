import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/map/map_pin.dart';
import '../application/dog_walk.dart';
import 'map_calls.dart';
import 'map_style.dart';
import 'pin_images.dart';

/// What part of the map is on screen.
typedef MapViewport = ({
  double south,
  double west,
  double north,
  double east,
  double zoom,
});

/// Everything the map screen hands the map. A separate type so tests can swap
/// the MapLibre view (a platform view, which can't run in a widget test) for a
/// stand-in that takes the same inputs.
class DogMapProps {
  const DogMapProps({
    required this.start,
    required this.startZoom,
    required this.pins,
    required this.now,
    required this.onIdle,
    required this.onPinTap,
    required this.onReady,
    this.selected,
    this.walk,
    this.covered,
    this.recentre = 0,
    this.showMe = true,
  });

  final ({double lat, double lon}) start;
  final double startZoom;
  final List<MapPin> pins;
  final DateTime now;
  final ValueChanged<MapViewport> onIdle;
  final ValueChanged<String> onPinTap;

  /// The dog open in the profile sheet; its pin is drawn larger.
  final String? selected;

  /// The style and the pin layers are in; the skeleton can go.
  final VoidCallback onReady;

  /// The planned dog walk, drawn as a dotted trail of paw stamps from where
  /// you are past each dog, with each stop's number on its pin.
  final DogWalk? walk;

  /// How much of the map's top is under the count strip and the walk's card.
  /// Asked after layout: the card grows when the walk is planned, and with the
  /// text size.
  final double Function()? covered;

  /// Each time this goes up, the map flies back to where you are (or where
  /// it opened) at the start zoom: the Map tab tapped again (round 5).
  final int recentre;

  /// Whether MapLibre draws the person's dot. Off without location
  /// permission: MapLibre asks for it itself, or fails, when it isn't given.
  final bool showMe;
}

/// Around a planned walk: a pin stands on its place, so the topmost stop needs
/// its height as well, the names go under the pins, and in less height than
/// [_walkHeight] the stops run into one another.
const _overStop = kPinHeight + 8;
const _underStop = 24.0;
const _walkHeight = 80.0;

/// The map a planned walk needs below whatever covers the map's top.
const kWalkRoom = _overStop + _underStop + _walkHeight;

/// The margins above and below a planned walk on a map [height] tall whose top
/// [covered] is under the strip and the card.
({double top, double bottom}) walkMargins(double height, double covered) {
  final top = covered + _overStop;
  final bottom = (height - top - _walkHeight).clamp(_underStop, 64.0);
  // Less map than kWalkRoom: MapLibre can't fit a walk into nothing.
  return (
    top: math.max(0.0, math.min(top, height - bottom - _underStop)),
    bottom: bottom,
  );
}

/// Left and right of a planned walk.
const _besideStop = 48.0;

/// How far the map zooms.
const _zoomRange = MinMaxZoomPreference(3, 18);

/// The camera that fits [path] between the [margins] of a map of this [size],
/// facing north and seen from straight above, as the map always is.
///
/// Worked out here because `CameraUpdate.newLatLngBounds` doesn't do it on an
/// iPhone: its margins are dropped, or with a duration they stay on the map
/// and the next zoom jumps by them (maplibre_gl 0.27.1).
CameraPosition walkCamera(
  Size size,
  ({double top, double bottom}) margins,
  List<WalkPoint> path,
) {
  // Web Mercator, the whole world 1 wide and 1 high.
  final xs = [for (final p in path) (p.lon + 180) / 360];
  final ys = [
    for (final p in path)
      0.5 -
          math.log(math.tan(math.pi / 4 + p.lat * math.pi / 360)) /
              (2 * math.pi),
  ];
  final west = xs.reduce(math.min), east = xs.reduce(math.max);
  final north = ys.reduce(math.min), south = ys.reduce(math.max);
  final width = math.max(1.0, size.width - 2 * _besideStop);
  final height = math.max(1.0, size.height - margins.top - margins.bottom);
  // The world is 512 points wide at zoom 0. One place alone has no size: the
  // closest zoom.
  final fits = math.min(width / (east - west), height / (south - north));
  final zoom = (math.log(fits / 512) / math.ln2)
      .clamp(_zoomRange.minZoom!, _zoomRange.maxZoom!);
  final world = 512 * math.pow(2, zoom);
  final y = (north + south) / 2 - (margins.top - margins.bottom) / 2 / world;
  final a = math.pi * (1 - 2 * y);
  return CameraPosition(
    target: LatLng(
      math.atan((math.exp(a) - math.exp(-a)) / 2) * 180 / math.pi,
      (west + east) / 2 * 360 - 180,
    ),
    zoom: zoom,
  );
}

/// The MapLibre map: notebook style, your dot, the dogs.
///
/// Every dog is a round photo pin (its map thumbnail, centred on the face by
/// Snoutbook 2's key-photo frame), at every zoom level. Pins close together
/// gather into one: the most recently seen dog's photo with a count, and a tap
/// zooms in on it. Pets have a thick highlighter ring, street dogs a thin ink
/// one, faded after a week. Names show from street level in, and from zoom 14
/// each pin has its 100 m circle (ADR-0033), from 13.5 since round 5.
/// Zoom buttons and "back to where you are" sit bottom right.
class DogMapView extends StatefulWidget {
  const DogMapView(this.props, {super.key});

  final DogMapProps props;

  @override
  State<DogMapView> createState() => _DogMapViewState();
}

class _DogMapViewState extends State<DogMapView> {
  static const _source = 'dog-pins';
  static const _pinLayer = 'pins';
  static const _clusterLayers = ['clusters', 'cluster-count'];
  static const _walkSource = 'dog-walk';

  /// The 100 m circle around each pin ([ADR-0033]): its own source, not
  /// clustered, drawn under the trail and the pins from zoom 13.5.
  static const _areaSource = 'dog-areas';

  /// Cluster scores: a dog with a photo beats one without, then the most
  /// recently seen, then the image number (unique, so a cluster's best score
  /// names exactly one image).
  static const _imgSpan = 100000;
  static const _photoBonus = 1e13;

  MapLibreMapController? _controller;
  bool _styleReady = false;

  /// Your position, for the "back to me" button. Held in memory only.
  LatLng? _me;

  /// Pin images by what they show (dog, kind, thumbnail): number and bytes.
  /// The bytes are kept because a style change (light/dark) drops the map's
  /// images and they are added again.
  final _imageIds = <String, int>{};
  final _imageBytes = <int, Uint8List>{};
  SnoutTokens? _imagesFor;
  int _sync = 0;

  @override
  void didUpdateWidget(DogMapView old) {
    super.didUpdateWidget(old);
    if (_styleReady &&
        (old.props.pins != widget.props.pins ||
            old.props.now != widget.props.now ||
            old.props.selected != widget.props.selected)) {
      unawaited(_syncPins());
    }
    if (_styleReady && old.props.walk != widget.props.walk) {
      // After this frame, when the walk's card has its new height.
      WidgetsBinding.instance
          .addPostFrameCallback((_) => unawaited(_syncWalk()));
    }
    if (old.props.recentre != widget.props.recentre) unawaited(_recentre());
  }

  /// Whether [c] is the map on screen. Asked after every wait: the map can be
  /// closed while a call to it is on its way.
  bool _isOpen(MapLibreMapController c) =>
      mounted && identical(c, _controller) && !c.isDisposed;

  /// Every call to the map goes through here.
  Future<void> _calls(
    Future<void> Function(MapLibreMapController c) calls,
  ) async {
    final c = _controller;
    if (c == null || !_isOpen(c)) return;
    await runMapCalls(() => _isOpen(c), () => calls(c));
  }

  Future<void> _moveTo(CameraUpdate to) => _calls((c) async {
        await c.animateCamera(to);
      });

  Future<void> _recentre() {
    final start = widget.props.start;
    return _moveTo(CameraUpdate.newLatLngZoom(
        _me ?? LatLng(start.lat, start.lon), widget.props.startZoom));
  }

  Future<void> _zoomBy(double by) => _moveTo(CameraUpdate.zoomBy(by));

  /// Hands the map the walk and brings all of it into view.
  Future<void> _syncWalk() => _calls(_drawWalk);

  Future<void> _drawWalk(MapLibreMapController c) async {
    if (!_styleReady) return;
    final size = context.size ?? Size.zero;
    final margins =
        walkMargins(size.height, widget.props.covered?.call() ?? 0);
    await c.setGeoJsonSource(_walkSource, _walkFeatures());
    if (!_isOpen(c)) return;
    final walk = widget.props.walk;
    if (walk == null) return;
    await c.animateCamera(CameraUpdate.newCameraPosition(
        walkCamera(size, margins, walk.path)));
  }

  Map<String, Object?> _walkFeatures() {
    final walk = widget.props.walk;
    if (walk == null) return const {'type': 'FeatureCollection', 'features': []};
    return {
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'properties': <String, Object?>{},
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              for (final p in walk.path) [p.lon, p.lat],
            ],
          },
        },
        for (var i = 0; i < walk.stops.length; i++)
          {
            'type': 'Feature',
            'properties': {'n': '${i + 1}'},
            'geometry': {
              'type': 'Point',
              'coordinates': [walk.stops[i].at.lon, walk.stops[i].at.lat],
            },
          },
      ],
    };
  }

  String _imageKey(MapPin pin) =>
      '${pin.dogId}|${pin.kind.name}|${pin.thumb?.hashCode ?? 0}';

  int _imageFor(MapPin pin) =>
      _imageIds.putIfAbsent(_imageKey(pin), () => _imageIds.length + 1);

  /// Draws the pins that have no image yet, adds them to the map, then hands
  /// the map the pins. A newer call wins over one still drawing.
  Future<void> _syncPins() => _calls(_drawPins);

  Future<void> _drawPins(MapLibreMapController c) async {
    if (!_styleReady) return;
    final sync = ++_sync;
    final t = context.snout;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    if (_imagesFor != t) {
      // Pins are painted in the theme's colours: draw them all again.
      _imagesFor = t;
      _imageBytes.clear();
    }
    final now = widget.props.now;
    for (final pin in widget.props.pins) {
      if (!pin.isShownAt(now)) continue;
      final id = _imageFor(pin);
      if (_imageBytes.containsKey(id)) continue;
      final pet = pin.kind == DogKind.pet;
      final bytes = await renderPhotoPin(
        thumbBase64: pin.thumb,
        name: pin.name,
        colors: (
          ring: pet ? t.highlighter : t.ink,
          paper: t.paper,
          mount: t.raised,
          ink: t.ink,
        ),
        ringWidth: pet ? 4 : 2,
        pixelRatio: ratio,
      );
      if (!_isOpen(c) || sync != _sync) return;
      _imageBytes[id] = bytes;
      await c.addImage('dog-$id', bytes);
      if (!_isOpen(c) || sync != _sync) return;
    }
    await c.setGeoJsonSource(_source, _features());
    if (!_isOpen(c) || sync != _sync) return;
    await c.setGeoJsonSource(_areaSource, _areaFeatures());
  }

  Map<String, Object?> _areaFeatures() {
    final now = widget.props.now;
    return {
      'type': 'FeatureCollection',
      'features': [
        for (final pin in widget.props.pins)
          if (pin.isShownAt(now))
            {
              'type': 'Feature',
              'properties': {'selected': pin.dogId == widget.props.selected},
              'geometry': {
                'type': 'Polygon',
                'coordinates': [
                  circleRing(pin.drawnAt.lat, pin.drawnAt.lon,
                      seed: pin.dogId),
                ],
              },
            },
      ],
    };
  }

  Map<String, Object?> _features() {
    final now = widget.props.now;
    return {
      'type': 'FeatureCollection',
      'features': [
        for (final pin in widget.props.pins)
          if (pin.isShownAt(now)) _feature(pin, now),
      ],
    };
  }

  Map<String, Object?> _feature(MapPin pin, DateTime now) {
    final img = _imageFor(pin);
    final seenDays =
        pin.seenAt.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
    final hasPhoto = pin.thumb?.isNotEmpty ?? false;
    return {
      'type': 'Feature',
      'id': pin.dogId,
      'properties': {
        'dogId': pin.dogId,
        'kind': pin.kind.name,
        'name': pin.name,
        'faded': pin.isFadedAt(now),
        'selected': pin.dogId == widget.props.selected,
        'img': img,
        'score': (hasPhoto ? _photoBonus : 0) + seenDays * _imgSpan + img,
      },
      'geometry': {
        'type': 'Point',
        'coordinates': [pin.drawnAt.lon, pin.drawnAt.lat],
      },
    };
  }

  void _onMapCreated(MapLibreMapController c) {
    _controller = c;
    c.onFeatureTapped.add(_onFeatureTapped);
  }

  void _onFeatureTapped(
    math.Point<double> point,
    LatLng at,
    String id,
    String layerId,
    Annotation? annotation,
  ) {
    if (!mounted) return;
    if (layerId == _pinLayer && id.isNotEmpty) {
      widget.props.onPinTap(id);
    } else if (_clusterLayers.contains(layerId)) {
      final zoom = _controller?.cameraPosition?.zoom ?? widget.props.startZoom;
      unawaited(
          _moveTo(CameraUpdate.newLatLngZoom(at, math.min(zoom + 2, 18))));
    }
  }

  // Runs again after every style change (light/dark), which drops our layers
  // and images.
  Future<void> _onStyleLoaded() => _calls(_addLayers);

  Future<void> _addLayers(MapLibreMapController c) async {
    final t = context.snout;
    _styleReady = false;
    // Stops a drawing still running: its pins have the old colours.
    _sync++;
    _imageBytes.clear();
    // The walk goes under the pins: a dotted ink line with paw stamps along
    // it, facing the way you walk.
    final paw = await renderPawStamp(
      color: t.ink,
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    if (!_isOpen(c)) return;
    await c.addImage('paw', paw);
    if (!_isOpen(c)) return;
    // Under everything: "around here", 100 m round each pin. Faint, so a
    // street full of dogs stays readable; stronger for the open one.
    await c.addSource(
      _areaSource,
      GeojsonSourceProperties(data: _areaFeatures()),
    );
    if (!_isOpen(c)) return;
    await c.addFillLayer(
      _areaSource,
      'pin-area-fill',
      FillLayerProperties(
        fillColor: css(t.highlighter),
        fillOpacity: ['case', ['get', 'selected'], 0.24, 0.1],
      ),
      minzoom: 13.5,
      enableInteraction: false,
    );
    if (!_isOpen(c)) return;
    await c.addLineLayer(
      _areaSource,
      'pin-area-line',
      LineLayerProperties(
        lineColor: css(t.ink),
        lineWidth: ['case', ['get', 'selected'], 1.6, 1.0],
        lineOpacity: ['case', ['get', 'selected'], 0.8, 0.45],
        // A pencilled dash: an area, not a fence.
        lineDasharray: [3, 2],
      ),
      minzoom: 13.5,
      enableInteraction: false,
    );
    if (!_isOpen(c)) return;
    await c.addSource(
      _walkSource,
      GeojsonSourceProperties(data: _walkFeatures()),
    );
    if (!_isOpen(c)) return;
    await c.addLineLayer(
      _walkSource,
      'walk-trail',
      LineLayerProperties(
        lineColor: css(t.ink),
        lineWidth: 2.5,
        lineOpacity: 0.55,
        lineDasharray: const [0.1, 2.2],
        lineCap: 'round',
        lineJoin: 'round',
      ),
      filter: ['==', ['geometry-type'], 'LineString'],
      enableInteraction: false,
    );
    if (!_isOpen(c)) return;
    await c.addSymbolLayer(
      _walkSource,
      'walk-paws',
      const SymbolLayerProperties(
        iconImage: 'paw',
        symbolPlacement: 'line',
        symbolSpacing: 64,
        iconRotationAlignment: 'map',
        iconRotate: 90,
        iconAllowOverlap: true,
        iconIgnorePlacement: true,
        iconOpacity: 0.85,
      ),
      filter: ['==', ['geometry-type'], 'LineString'],
      enableInteraction: false,
    );
    if (!_isOpen(c)) return;
    await c.addSource(
      _source,
      GeojsonSourceProperties(
        data: _features(),
        cluster: true,
        clusterRadius: 44,
        clusterMaxZoom: 16,
        clusterProperties: {
          'best': ['max', ['get', 'score']],
        },
        promoteId: 'dogId',
      ),
    );
    if (!_isOpen(c)) return;
    const anchor = 'bottom';
    // The count sits on the frame's top right: the frame's centre is
    // kPinHeight - 23 above the tip.
    const badge = [15.0, -(kPinHeight - 23) - 14];
    await c.addSymbolLayer(
      _source,
      'clusters',
      const SymbolLayerProperties(
        iconImage: [
          'concat',
          'dog-',
          ['to-string', ['%', ['get', 'best'], _imgSpan]],
        ],
        iconAnchor: anchor,
        iconAllowOverlap: true,
        iconIgnorePlacement: true,
      ),
      filter: ['has', 'point_count'],
    );
    if (!_isOpen(c)) return;
    await c.addCircleLayer(
      _source,
      'cluster-count',
      CircleLayerProperties(
        circleRadius: 10,
        circleColor: css(t.ink),
        circleStrokeColor: css(t.paper),
        circleStrokeWidth: 1.5,
        circleTranslate: badge,
        circleTranslateAnchor: 'viewport',
      ),
      filter: ['has', 'point_count'],
    );
    if (!_isOpen(c)) return;
    await c.addSymbolLayer(
      _source,
      'cluster-count-text',
      SymbolLayerProperties(
        textField: ['get', 'point_count_abbreviated'],
        textFont: ['Noto Sans Bold'],
        textSize: 11,
        textColor: css(t.paper),
        textAllowOverlap: true,
        textIgnorePlacement: true,
        textTranslate: badge,
        textTranslateAnchor: 'viewport',
      ),
      filter: ['has', 'point_count'],
      enableInteraction: false,
    );
    if (!_isOpen(c)) return;
    await c.addSymbolLayer(
      _source,
      _pinLayer,
      const SymbolLayerProperties(
        iconImage: ['concat', 'dog-', ['to-string', ['get', 'img']]],
        iconAnchor: anchor,
        iconAllowOverlap: true,
        iconIgnorePlacement: true,
        iconOpacity: [
          'case',
          ['get', 'selected'], 1.0,
          ['get', 'faded'], 0.5,
          1.0,
        ],
        iconSize: ['case', ['get', 'selected'], 1.25, 1.0],
        // Most recently seen on top.
        symbolSortKey: ['get', 'score'],
      ),
      filter: ['!', ['has', 'point_count']],
    );
    if (!_isOpen(c)) return;
    await c.addSymbolLayer(
      _source,
      'pins-name',
      SymbolLayerProperties(
        textField: ['get', 'name'],
        textFont: ['Noto Sans Bold'],
        textSize: 13,
        textAnchor: 'top',
        textOffset: [0, 0.2],
        textOptional: true,
        textColor: css(t.ink),
        textHaloColor: css(t.paper),
        textHaloWidth: 2,
      ),
      filter: ['!', ['has', 'point_count']],
      minzoom: 15,
      enableInteraction: false,
    );
    if (!_isOpen(c)) return;
    // Each stop's number on its pin's top left, in highlighter.
    const stopBadge = [-15.0, -(kPinHeight - 23) - 14];
    await c.addCircleLayer(
      _walkSource,
      'walk-stop',
      CircleLayerProperties(
        circleRadius: 10,
        circleColor: css(t.highlighter),
        circleStrokeColor: css(t.ink),
        circleStrokeWidth: 1.5,
        circleTranslate: stopBadge,
        circleTranslateAnchor: 'viewport',
      ),
      filter: ['==', ['geometry-type'], 'Point'],
      enableInteraction: false,
    );
    if (!_isOpen(c)) return;
    await c.addSymbolLayer(
      _walkSource,
      'walk-stop-n',
      SymbolLayerProperties(
        textField: ['get', 'n'],
        textFont: ['Noto Sans Bold'],
        textSize: 11,
        textColor: css(t.onHighlighter),
        textAllowOverlap: true,
        textIgnorePlacement: true,
        textTranslate: stopBadge,
        textTranslateAnchor: 'viewport',
      ),
      filter: ['==', ['geometry-type'], 'Point'],
      enableInteraction: false,
    );
    if (!_isOpen(c)) return;
    _styleReady = true;
    widget.props.onReady();
    await _syncPins();
    await _reportViewport();
  }

  Future<void> _reportViewport() => _calls(_readViewport);

  Future<void> _readViewport(MapLibreMapController c) async {
    if (!_styleReady) return;
    final region = await c.getVisibleRegion();
    if (!_isOpen(c)) return;
    final zoom = c.cameraPosition?.zoom ?? widget.props.startZoom;
    widget.props.onIdle((
      south: region.southwest.latitude,
      west: region.southwest.longitude,
      north: region.northeast.latitude,
      east: region.northeast.longitude,
      zoom: zoom,
    ));
  }

  Future<void> _backToMe() async {
    final me = _me;
    if (me == null) return;
    final zoom = math.max(_controller?.cameraPosition?.zoom ?? 15, 15.0);
    await _moveTo(CameraUpdate.newLatLngZoom(me, zoom));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final start = widget.props.start;
    return Stack(
      children: [
        MapLibreMap(
          styleString: jsonEncode(notebookMapStyle(t)),
          initialCameraPosition: CameraPosition(
            target: LatLng(start.lat, start.lon),
            zoom: widget.props.startZoom,
          ),
          onMapCreated: _onMapCreated,
          onStyleLoadedCallback: _onStyleLoaded,
          onCameraIdle: _reportViewport,
          // Everything drawn is in our own layers. The plugin's unused
          // annotation layers would be added in calls it doesn't guard, which
          // fail uncaught when the map is closed meanwhile.
          annotationOrder: const [],
          trackCameraPosition: true,
          // Drawn by MapLibre from the device; never stored, sent or logged.
          myLocationEnabled: widget.props.showMe,
          myLocationTrackingMode: MyLocationTrackingMode.none,
          onUserLocationUpdated: (location) => _me = location.position,
          compassEnabled: false,
          rotateGesturesEnabled: false,
          tiltGesturesEnabled: false,
          minMaxZoomPreference: _zoomRange,
          foregroundLoadColor: t.paper,
        ),
        Positioned(
          right: 12,
          bottom: 44,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // One-handed zoom: pinching with a thumb is hard.
              IconButton.outlined(
                key: const Key('map-zoom-in'),
                tooltip: 'Zoom in',
                onPressed: () => _zoomBy(1),
                style: IconButton.styleFrom(backgroundColor: t.raised),
                icon: Icon(Icons.add, color: t.ink),
              ),
              const SizedBox(height: 8),
              IconButton.outlined(
                key: const Key('map-zoom-out'),
                tooltip: 'Zoom out',
                onPressed: () => _zoomBy(-1),
                style: IconButton.styleFrom(backgroundColor: t.raised),
                icon: Icon(Icons.remove, color: t.ink),
              ),
              const SizedBox(height: 16),
              IconButton.outlined(
                tooltip: 'Back to where you are',
                onPressed: _backToMe,
                style: IconButton.styleFrom(backgroundColor: t.raised),
                icon: Icon(PhosphorIcons.crosshair(), color: t.ink),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
