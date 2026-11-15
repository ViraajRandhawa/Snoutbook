import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/map/map_pin.dart';
import 'map_style.dart';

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
  });

  final ({double lat, double lon}) start;
  final double startZoom;
  final List<MapPin> pins;
  final DateTime now;
  final ValueChanged<MapViewport> onIdle;
  final ValueChanged<String> onPinTap;

  /// The style and the pin layers are in; the skeleton can go.
  final VoidCallback onReady;
}

/// The MapLibre map: notebook style, your dot, the dogs.
///
/// Street dogs are small solid ink dots, faded after a week. Pets are larger
/// highlighter rings: a pet's pin is an area, not a spot. Names show from
/// street level in.
class DogMapView extends StatefulWidget {
  const DogMapView(this.props, {super.key});

  final DogMapProps props;

  @override
  State<DogMapView> createState() => _DogMapViewState();
}

class _DogMapViewState extends State<DogMapView> {
  static const _source = 'dog-pins';
  static const _pinLayers = ['pins-pet', 'pins-street'];

  MapLibreMapController? _controller;
  bool _styleReady = false;

  /// Your position, for the "back to me" button. Held in memory only.
  LatLng? _me;

  @override
  void didUpdateWidget(DogMapView old) {
    super.didUpdateWidget(old);
    if (_styleReady &&
        (old.props.pins != widget.props.pins ||
            old.props.now != widget.props.now)) {
      _controller?.setGeoJsonSource(_source, _features());
    }
  }

  Map<String, Object?> _features() {
    final now = widget.props.now;
    return {
      'type': 'FeatureCollection',
      'features': [
        for (final pin in widget.props.pins)
          if (pin.isShownAt(now))
            {
              'type': 'Feature',
              'id': pin.dogId,
              'properties': {
                'dogId': pin.dogId,
                'kind': pin.kind.name,
                'name': pin.name,
                'faded': pin.isFadedAt(now),
              },
              'geometry': {
                'type': 'Point',
                'coordinates': [pin.drawnAt.lon, pin.drawnAt.lat],
              },
            },
      ],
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
    if (_pinLayers.contains(layerId) && id.isNotEmpty) {
      widget.props.onPinTap(id);
    }
  }

  // Runs again after every style change (light/dark), which drops our layers.
  Future<void> _onStyleLoaded() async {
    final c = _controller;
    if (c == null || !mounted) return;
    final t = context.snout;
    _styleReady = false;
    await c.addGeoJsonSource(_source, _features(), promoteId: 'dogId');
    await c.addCircleLayer(
      _source,
      'pins-pet',
      CircleLayerProperties(
        circleRadius: _byZoom(6, 16),
        circleColor: css(t.highlighter),
        circleOpacity: 0.45,
        circleStrokeColor: css(t.ink),
        circleStrokeWidth: 1.5,
      ),
      filter: ['==', ['get', 'kind'], 'pet'],
    );
    await c.addCircleLayer(
      _source,
      'pins-street',
      CircleLayerProperties(
        circleRadius: _byZoom(4, 8),
        circleColor: css(t.ink),
        circleOpacity: ['case', ['get', 'faded'], 0.4, 1.0],
        circleStrokeColor: css(t.paper),
        circleStrokeWidth: 2,
        circleStrokeOpacity: ['case', ['get', 'faded'], 0.4, 1.0],
      ),
      filter: ['==', ['get', 'kind'], 'street'],
    );
    await c.addSymbolLayer(
      _source,
      'pins-name',
      SymbolLayerProperties(
        textField: ['get', 'name'],
        textFont: ['Noto Sans Bold'],
        textSize: 12,
        textAnchor: 'top',
        textOffset: [0, 1.1],
        textOptional: true,
        textColor: css(t.ink),
        textHaloColor: css(t.paper),
        textHaloWidth: 1.5,
      ),
      minzoom: 15,
      enableInteraction: false,
    );
    if (!mounted) return;
    _styleReady = true;
    widget.props.onReady();
    await _reportViewport();
  }

  static List<Object> _byZoom(num far, num near) =>
      ['interpolate', ['linear'], ['zoom'], 11, far, 17, near];

  Future<void> _reportViewport() async {
    final c = _controller;
    if (c == null || !_styleReady) return;
    final region = await c.getVisibleRegion();
    final zoom = c.cameraPosition?.zoom ?? widget.props.startZoom;
    if (!mounted) return;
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
    final c = _controller;
    if (me == null || c == null) return;
    final zoom = math.max(c.cameraPosition?.zoom ?? 15, 15.0);
    await c.animateCamera(CameraUpdate.newLatLngZoom(me, zoom));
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
          trackCameraPosition: true,
          // Drawn by MapLibre from the device; never stored, sent or logged.
          myLocationEnabled: true,
          myLocationTrackingMode: MyLocationTrackingMode.none,
          onUserLocationUpdated: (location) => _me = location.position,
          compassEnabled: false,
          rotateGesturesEnabled: false,
          tiltGesturesEnabled: false,
          minMaxZoomPreference: const MinMaxZoomPreference(3, 18),
          foregroundLoadColor: t.paper,
        ),
        Positioned(
          right: 12,
          bottom: 44,
          child: IconButton.outlined(
            tooltip: 'Back to where you are',
            onPressed: _backToMe,
            style: IconButton.styleFrom(backgroundColor: t.raised),
            icon: Icon(PhosphorIcons.crosshair(), color: t.ink),
          ),
        ),
      ],
    );
  }
}
