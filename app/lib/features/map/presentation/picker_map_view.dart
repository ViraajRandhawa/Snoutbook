import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../../core/location/geohash.dart';
import '../../../core/theme/snout_tokens.dart';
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
    required this.cell,
    required this.onIdle,
  });

  final LatLon start;
  final double startZoom;
  final PickerGoTo? goTo;

  /// The square that would be stored, drawn so the person sees how coarse it
  /// is; null when there is no pin yet.
  final GeohashCell? cell;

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
  static const _source = 'picked-cell';

  MapLibreMapController? _controller;
  bool _styleReady = false;

  @override
  void didUpdateWidget(PickerMapView old) {
    super.didUpdateWidget(old);
    final goTo = widget.props.goTo;
    if (goTo != null && goTo.seq != old.props.goTo?.seq) {
      _controller?.animateCamera(CameraUpdate.newLatLngZoom(
          LatLng(goTo.at.lat, goTo.at.lon), goTo.zoom));
    }
    if (_styleReady && widget.props.cell != old.props.cell) {
      _controller?.setGeoJsonSource(_source, _cellFeature());
    }
  }

  Map<String, Object?> _cellFeature() {
    final c = widget.props.cell;
    return {
      'type': 'FeatureCollection',
      'features': [
        if (c != null)
          {
            'type': 'Feature',
            'properties': <String, Object?>{},
            'geometry': {
              'type': 'Polygon',
              'coordinates': [
                [
                  [c.west, c.south],
                  [c.east, c.south],
                  [c.east, c.north],
                  [c.west, c.north],
                  [c.west, c.south],
                ],
              ],
            },
          },
      ],
    };
  }

  Future<void> _onStyleLoaded() async {
    final c = _controller;
    if (c == null || !mounted) return;
    final t = context.snout;
    _styleReady = false;
    await c.addGeoJsonSource(_source, _cellFeature());
    await c.addFillLayer(
      _source,
      'picked-cell-fill',
      FillLayerProperties(fillColor: css(t.highlighter), fillOpacity: 0.35),
      enableInteraction: false,
    );
    await c.addLineLayer(
      _source,
      'picked-cell-line',
      LineLayerProperties(lineColor: css(t.ink), lineWidth: 1.2),
      enableInteraction: false,
    );
    if (mounted) _styleReady = true;
  }

  void _onIdle() {
    final c = _controller;
    final cam = c?.cameraPosition;
    if (cam == null) return;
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
      onMapClick: (_, at) => _controller?.animateCamera(CameraUpdate.newLatLng(at)),
      trackCameraPosition: true,
      // The picker sits in a scrolling form: the map, not the page, takes a
      // drag that starts on it.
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
