import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../../core/theme/snout_tokens.dart';
import '../../../data/map/map_pin.dart' show circleRing;
import 'map_calls.dart';
import 'map_style.dart';

typedef LatLon = ({double lat, double lon});

/// Where the picker wants the map to go. [seq] goes up with each request, so
/// the same place can be asked for twice.
typedef PickerGoTo = ({LatLon at, double zoom, int seq});

/// Everything the location picker hands its map. A separate type so tests can
/// swap the MapLibre view (a platform view) for a stand-in.
class PickerMapProps {
  const PickerMapProps({
    required this.start,
    required this.startZoom,
    required this.goTo,
    required this.centre,
    required this.onIdle,
  });

  final LatLon start;
  final double startZoom;
  final PickerGoTo? goTo;

  /// The picked spot, where the pin is: a 100 m circle is drawn
  /// around it, as others will see it ([ADR-0033]); null when there is no pin
  /// yet.
  final LatLon? centre;

  /// The camera stopped: the centre (where the pin is drawn) and the zoom.
  final void Function(LatLon centre, double zoom) onIdle;
}

/// The picker's small MapLibre map. The pin itself is a Flutter widget over the
/// centre (see LocationPicker); moving the map moves the place under it, and a
/// tap moves the map there.
class PickerMapView extends StatefulWidget {
  const PickerMapView(this.props, {super.key});

  final PickerMapProps props;

  @override
  State<PickerMapView> createState() => _PickerMapViewState();
}

class _PickerMapViewState extends State<PickerMapView> {
  static const _source = 'picked-area';

  MapLibreMapController? _controller;
  bool _styleReady = false;

  /// Whether [c] is the map on screen (see DogMapView).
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

  @override
  void didUpdateWidget(PickerMapView old) {
    super.didUpdateWidget(old);
    final goTo = widget.props.goTo;
    if (goTo != null && goTo.seq != old.props.goTo?.seq) {
      unawaited(_moveTo(CameraUpdate.newLatLngZoom(
          LatLng(goTo.at.lat, goTo.at.lon), goTo.zoom)));
    }
    if (_styleReady && widget.props.centre != old.props.centre) {
      unawaited(
          _calls((c) => c.setGeoJsonSource(_source, _areaFeature())));
    }
  }

  Map<String, Object?> _areaFeature() {
    final c = widget.props.centre;
    return {
      'type': 'FeatureCollection',
      'features': [
        if (c != null)
          {
            'type': 'Feature',
            'properties': <String, Object?>{},
            'geometry': {
              'type': 'Polygon',
              'coordinates': [circleRing(c.lat, c.lon)],
            },
          },
      ],
    };
  }

  Future<void> _onStyleLoaded() => _calls(_addLayers);

  Future<void> _addLayers(MapLibreMapController c) async {
    final t = context.snout;
    _styleReady = false;
    await c.addGeoJsonSource(_source, _areaFeature());
    if (!_isOpen(c)) return;
    await c.addFillLayer(
      _source,
      'picked-area-fill',
      FillLayerProperties(fillColor: css(t.highlighter), fillOpacity: 0.3),
      enableInteraction: false,
    );
    if (!_isOpen(c)) return;
    await c.addLineLayer(
      _source,
      'picked-area-line',
      LineLayerProperties(lineColor: css(t.ink), lineWidth: 1.2),
      enableInteraction: false,
    );
    if (_isOpen(c)) _styleReady = true;
  }

  void _onIdle() {
    final c = _controller;
    final cam = c?.cameraPosition;
    if (!mounted || cam == null) return;
    widget.props.onIdle(
        (lat: cam.target.latitude, lon: cam.target.longitude), cam.zoom);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final start = widget.props.start;
    return MapLibreMap(
      styleString: jsonEncode(notebookMapStyle(t)),
      initialCameraPosition: CameraPosition(
        target: LatLng(start.lat, start.lon),
        zoom: widget.props.startZoom,
      ),
      onMapCreated: (c) => _controller = c,
      onStyleLoadedCallback: _onStyleLoaded,
      onCameraIdle: _onIdle,
      onMapClick: (_, at) => unawaited(_moveTo(CameraUpdate.newLatLng(at))),
      // As on the dog map: no annotation layers of the plugin's.
      annotationOrder: const [],
      trackCameraPosition: true,
      // The picker fills its own full-screen sheet (round 8), with nothing
      // scrolling under it: the map takes every drag that starts on it.
      gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{
        Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
      },
      myLocationEnabled: false,
      compassEnabled: false,
      rotateGesturesEnabled: false,
      tiltGesturesEnabled: false,
      minMaxZoomPreference: const MinMaxZoomPreference(3, 18),
      foregroundLoadColor: t.paper,
    );
  }
}
