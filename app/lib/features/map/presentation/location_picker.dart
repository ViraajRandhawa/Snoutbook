import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/location/geohash.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/map/map_pin.dart';
import '../data/area_geocoder.dart';
import '../data/map_location.dart';
import 'map_attribution.dart';
import 'picker_map_view.dart';

/// Where the picker stands.
enum PickStatus {
  /// Nothing typed that was looked up, and no pin.
  empty,

  /// Looking the typed area up.
  searching,

  /// The typed area was found; the pin is there.
  found,

  /// The typed area couldn't be found and there is no pin: one must be placed
  /// by hand before the dog can be registered.
  notFound,

  /// The pin was put by hand (moving the map, or "Use where I am").
  placed,
}

/// What [LocationPicker] reports. Only [cell] (and [areaGeohash], its prefix)
/// may be stored; the exact point never leaves the picker (ADR-0025).
@immutable
class PickedLocation {
  const PickedLocation({
    required this.areaLabel,
    required this.status,
    this.cell,
  });

  /// What the person typed, trimmed; '' if nothing.
  final String areaLabel;

  final PickStatus status;

  /// The pin's cell at the dog kind's precision (geohash-7 for a street dog,
  /// geohash-6 for a pet: `DogKind.pinPrecision`, as the rules enforce), or
  /// null while there is no pin.
  final String? cell;

  /// The dog's ~5 km area (`approxLocation.geohash`): the cell's first five
  /// characters.
  String? get areaGeohash => cell?.substring(0, kGeohashPrecision);

  /// The area couldn't be found: registering must wait for a pin.
  bool get pinRequired => status == PickStatus.notFound;

  /// The person put the pin themselves (moved the map, or "Use where I am"),
  /// rather than it coming from the typed area.
  bool get placedByHand => status == PickStatus.placed;

  /// A lookup is running; its answer may still move the pin.
  bool get busy => status == PickStatus.searching;

  @override
  bool operator ==(Object other) =>
      other is PickedLocation &&
      other.areaLabel == areaLabel &&
      other.status == status &&
      other.cell == cell;

  @override
  int get hashCode => Object.hash(areaLabel, status, cell);

  @override
  String toString() => 'PickedLocation($status, "$areaLabel", $cell)';
}

/// Where a dog lives, for Add Dog and Edit details: the area as text, turned
/// into a pin by the phone's geocoder, and a small map to drop or move the pin
/// by hand ("couldn't find that place" makes the pin required).
///
/// The pin is the map's centre: moving the map moves the place under it, and a
/// tap moves the map there. It only counts from street-level zoom (13) in. The
/// highlighted square is exactly what will be saved.
class LocationPicker extends ConsumerStatefulWidget {
  const LocationPicker({
    super.key,
    required this.kind,
    required this.onChanged,
    this.dogName,
    this.initialAreaLabel = '',
    this.initialCell,
    this.mapBuilder,
  });

  /// Decides the stored precision. When it changes, [onChanged] reports the
  /// pin again at the new precision.
  final DogKind kind;

  final ValueChanged<PickedLocation> onChanged;

  /// For the hints ("where Fofo lives"); "the dog" if null or empty.
  final String? dogName;

  final String initialAreaLabel;

  /// A cell saved before (Edit details): the pin starts at its centre.
  final String? initialCell;

  /// Tests swap the MapLibre view for a stand-in.
  @visibleForTesting
  final Widget Function(PickerMapProps props)? mapBuilder;

  @override
  ConsumerState<LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends ConsumerState<LocationPicker> {
  /// From this zoom in the centre pin counts (and is drawn).
  static const minPinZoom = 13.0;
  static const _india = (lat: 22.5, lon: 79.0);
  static const _debounce = Duration(milliseconds: 900);

  late final TextEditingController _text;
  Timer? _timer;
  int _lookup = 0;
  int _seq = 0;

  LatLon? _point;
  PickStatus _status = PickStatus.empty;
  bool _lookupFailed = false;
  String? _problem;
  bool _locating = false;

  late LatLon _start;
  late double _startZoom;
  double _zoom = 4;
  PickerGoTo? _goTo;

  double get _pinZoom => widget.kind == DogKind.street ? 16 : 14;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.initialAreaLabel);
    final saved = widget.initialCell;
    if (saved != null && saved.length >= kGeohashPrecision) {
      final c = decodeGeohash(saved);
      _point = (lat: c.centreLatitude, lon: c.centreLongitude);
      _status = PickStatus.placed;
      _start = _point!;
      _startZoom = _zoom = _pinZoom;
    } else {
      _start = _india;
      _startZoom = _zoom = 4;
      unawaited(_startNearby());
    }
  }

  /// If location is already allowed, start the map near the phone, zoomed out
  /// past [minPinZoom] so no pin is placed without a person moving the map.
  /// Never asks for permission.
  Future<void> _startNearby() async {
    final location = ref.read(mapLocationProvider);
    if (await location.access(ask: false) != MapAccess.granted) return;
    final p = await location.roughPosition();
    if (p == null || !mounted || _point != null || _goTo != null) return;
    _move(p, 12);
  }

  @override
  void didUpdateWidget(LocationPicker old) {
    super.didUpdateWidget(old);
    // After the frame: the parent is mid-build, and its onChanged may well
    // change state.
    if (old.kind != widget.kind) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _emit();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _text.dispose();
    super.dispose();
  }

  String? get _cell => _point == null
      ? null
      : encodeGeohash(_point!.lat, _point!.lon,
          precision: widget.kind.pinPrecision);

  void _emit() => widget.onChanged(PickedLocation(
        areaLabel: _text.text.trim(),
        status: _status,
        cell: _cell,
      ));

  void _set(void Function() change) {
    if (!mounted) return;
    setState(change);
    _emit();
  }

  void _move(LatLon to, double zoom) {
    setState(() => _goTo = (at: to, zoom: zoom, seq: ++_seq));
  }

  void _onTextChanged(String v) {
    _timer?.cancel();
    if (v.trim().length < 3) {
      _lookup++; // drop an answer still on its way
      _set(() {
        _lookupFailed = false;
        if (_status == PickStatus.searching ||
            _status == PickStatus.notFound ||
            (_status == PickStatus.found && v.trim().isEmpty)) {
          _status = PickStatus.empty;
          _point = null;
        }
      });
      return;
    }
    _emit();
    _timer = Timer(_debounce, _search);
  }

  Future<void> _search() async {
    _timer?.cancel();
    final query = _text.text.trim();
    if (query.length < 3) return;
    final token = ++_lookup;
    final before = _status;
    _set(() {
      _problem = null;
      _status = PickStatus.searching;
    });
    final hit = await ref.read(areaGeocoderProvider).find(query);
    if (!mounted || token != _lookup) return;
    if (hit == null) {
      _set(() {
        _lookupFailed = true;
        // A pin put by hand stays; a pin from an earlier lookup goes with it.
        if (before == PickStatus.placed && _point != null) {
          _status = PickStatus.placed;
        } else {
          _status = PickStatus.notFound;
          _point = null;
        }
      });
      return;
    }
    _set(() {
      _lookupFailed = false;
      _point = hit;
      _status = PickStatus.found;
    });
    _move(hit, _pinZoom);
  }

  void _onIdle(LatLon centre, double zoom) {
    if (!mounted) return;
    setState(() => _zoom = zoom);
    final p = _point;
    // The camera arriving where the picker sent it is not a move by hand.
    if (p != null &&
        (p.lat - centre.lat).abs() < 1e-4 &&
        (p.lon - centre.lon).abs() < 1e-4) {
      return;
    }
    if (zoom < minPinZoom) return;
    _set(() {
      _point = centre;
      _status = PickStatus.placed;
      _problem = null;
    });
  }

  Future<void> _useWhereIAm() async {
    setState(() {
      _locating = true;
      _problem = null;
    });
    final fix = await ref.read(mapLocationProvider).pinCell(widget.kind);
    if (!mounted) return;
    setState(() => _locating = false);
    final cell = fix.cell;
    if (cell == null) {
      setState(() => _problem = pinProblemText(fix.problem!));
      return;
    }
    // Only the cell is known from here on: the pin goes to its centre.
    final c = decodeGeohash(cell);
    final at = (lat: c.centreLatitude, lon: c.centreLongitude);
    _lookup++;
    _timer?.cancel();
    _set(() {
      _point = at;
      _status = PickStatus.placed;
      _lookupFailed = false;
    });
    _move(at, _pinZoom);
  }

  String get _name {
    final n = widget.dogName?.trim() ?? '';
    return n.isEmpty ? 'the dog' : n;
  }

  String get _hint {
    final zoomedOut = _zoom < minPinZoom;
    return switch (_status) {
      PickStatus.searching => 'Looking for that place…',
      PickStatus.notFound =>
        'We couldn’t find that place. Move the map to put the pin where '
            '$_name lives.',
      PickStatus.found => 'Found it. Move the map if the pin is off.',
      PickStatus.placed when _lookupFailed =>
        'We couldn’t find that place, so the pin stays where you put it.',
      PickStatus.placed => 'Pin placed. Move the map to change it.',
      PickStatus.empty when zoomedOut =>
        'Type the area, or zoom in and move the map to where $_name lives.',
      PickStatus.empty => 'Move the map to where $_name lives.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final cell = _cell;
    final props = PickerMapProps(
      start: _start,
      startZoom: _startZoom,
      goTo: _goTo,
      cell: cell == null ? null : decodeGeohash(cell),
      onIdle: _onIdle,
    );
    final showPin = _zoom >= minPinZoom;
    final warn = _status == PickStatus.notFound || _problem != null;
    final muted =
        theme.textTheme.bodySmall?.copyWith(color: t.inkMuted, height: 1.4);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _text,
          textInputAction: TextInputAction.search,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: 'Area / locality',
            hintText: 'e.g. Indiranagar, Bengaluru',
            suffixIcon: _status == PickStatus.searching
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    tooltip: 'Find this place',
                    icon: Icon(PhosphorIcons.magnifyingGlass()),
                    onPressed: _search,
                  ),
          ),
          onChanged: _onTextChanged,
          onSubmitted: (_) => _search(),
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border.all(color: warn ? t.redPencil : t.rule),
              borderRadius: BorderRadius.circular(4),
            ),
            child: SizedBox(
              height: 200,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Semantics(
                      label: 'Map. Move it to put the pin where $_name lives.',
                      child: widget.mapBuilder?.call(props) ??
                          PickerMapView(props),
                    ),
                  ),
                  if (showPin)
                    IgnorePointer(
                      child: Center(
                        // The icon's tip sits on the centre.
                        child: Transform.translate(
                          offset: const Offset(0, -14),
                          child: Icon(PhosphorIcons.mapPin(),
                              key: const Key('picker-pin'),
                              size: 30,
                              color: t.ink),
                        ),
                      ),
                    ),
                  const Positioned(
                      left: 0, bottom: 0, child: MapAttribution()),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (warn) ...[
              Icon(PhosphorIcons.warning(), size: 16, color: t.redPencil),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Text(
                _problem ?? _hint,
                style: warn ? muted?.copyWith(color: t.redPencil) : muted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          widget.kind == DogKind.street
              ? 'Only the ~150 m square is saved, never the exact spot.'
              : 'Only the ~1 km square is saved, never the exact spot.',
          style: muted,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _locating ? null : _useWhereIAm,
            icon: Icon(PhosphorIcons.crosshair()),
            label: Text(_locating ? 'Finding where you are…' : 'Use where I am'),
          ),
        ),
      ],
    );
  }
}
