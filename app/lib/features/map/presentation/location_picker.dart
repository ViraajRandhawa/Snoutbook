import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/location/geohash.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/dogs/dog.dart' show HomeSource;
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
  /// by hand before the dog can be saved.
  notFound,

  /// The pin was put by hand (moving the map, or "I'm with the dog now"), or
  /// is the place saved before (Edit dog).
  placed,
}

/// What [LocationPicker] reports. Only [cell] (and [areaGeohash], its prefix)
/// may be stored; the exact point never leaves the picker (ADR-0026).
@immutable
class PickedLocation {
  const PickedLocation({
    required this.areaLabel,
    required this.status,
    this.city = '',
    this.cell,
    this.source,
  });

  /// What the person typed as the area, trimmed; '' if nothing.
  final String areaLabel;

  /// The town or city, trimmed; '' if nothing.
  final String city;

  final PickStatus status;

  /// The pin's cell: geohash-8 (~38 × 19 m) for both kinds
  /// (`DogKind.pinPrecision`, ADR-0033; the rules refuse anything finer), or
  /// null while there is no pin.
  final String? cell;

  /// How the pin got there ([HomeSource]), or null while there is none or it
  /// is still the place saved before.
  final String? source;

  /// The dog's ~5 km area (`approxLocation.geohash`): the cell's first five
  /// characters.
  String? get areaGeohash => cell?.substring(0, kGeohashPrecision);

  /// The area couldn't be found: saving must wait for a pin.
  bool get pinRequired => status == PickStatus.notFound;

  /// The person put the pin themselves rather than it coming from the area.
  bool get placedByHand => status == PickStatus.placed;

  /// A lookup is running; its answer may still move the pin.
  bool get busy => status == PickStatus.searching;

  /// A place that can be saved: there is a pin, no lookup is running, and a
  /// pin that came from the area has its city (the city is only optional when
  /// the pin was put by hand).
  bool get ready =>
      cell != null &&
      !busy &&
      (status != PickStatus.found || city.isNotEmpty);

  @override
  bool operator ==(Object other) =>
      other is PickedLocation &&
      other.areaLabel == areaLabel &&
      other.city == city &&
      other.status == status &&
      other.cell == cell &&
      other.source == source;

  @override
  int get hashCode => Object.hash(areaLabel, city, status, cell, source);

  @override
  String toString() =>
      'PickedLocation($status, "$areaLabel", "$city", $cell, $source)';
}

/// Tests put a stand-in for the MapLibre view here, so a screen that holds a
/// picker (Add dog, Edit dog) can be pumped without a map.
final pickerMapBuilderProvider =
    Provider<Widget Function(PickerMapProps props)?>((ref) => null);

/// Where a dog lives, for Add Dog and Edit dog: the area and city as text,
/// turned into a pin by the phone's geocoder. "Drop a pin instead" opens a
/// small map to put the pin anywhere by hand, and the map also opens to show
/// (and adjust) a place that was found, or when a place can't be found.
///
/// The phone's position is only used for the dog's place when the person taps
/// "I'm with the dog now". If location is already allowed, the map may *start*
/// near the phone, zoomed out so that no pin is placed by it.
///
/// The pin is the map's centre: moving the map moves the place under it. It
/// only counts from street-level zoom (13) in. The highlighted square is
/// exactly what will be saved.
class LocationPicker extends ConsumerStatefulWidget {
  const LocationPicker({
    super.key,
    required this.kind,
    required this.onChanged,
    this.dogName,
    this.verb = 'lives',
    this.initialAreaLabel = '',
    this.initialCity = '',
    this.initialCell,
    this.mapBuilder,
  });

  /// Decides the stored precision. When it changes, [onChanged] reports the
  /// pin again at the new precision.
  final DogKind kind;

  final ValueChanged<PickedLocation> onChanged;

  /// For the hints ("where Fofo lives"); "the dog" if null or empty.
  final String? dogName;

  /// What the dog does at the place: "where Fofo [verb]".
  final String verb;

  final String initialAreaLabel;
  final String initialCity;

  /// A cell saved before (Edit dog): the pin starts at its centre. Without
  /// one, a saved area is looked up as soon as the picker opens.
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

  late final TextEditingController _area;
  late final TextEditingController _city;
  Timer? _timer;
  int _lookup = 0;
  int _seq = 0;

  LatLon? _point;
  PickStatus _status = PickStatus.empty;
  bool _lookupFailed = false;
  String? _problem;
  bool _locating = false;

  /// The person asked for the map ("Drop a pin instead").
  bool _pinMode = false;

  /// The pin is the phone's position ("I'm with the dog now").
  bool _here = false;

  /// The pin is still the place saved before (Edit dog).
  bool _saved = false;

  /// Where the phone roughly is, if location was already allowed: only where
  /// the map starts.
  LatLon? _nearby;

  /// The map has been shown; from then on it stays.
  bool _mapOpen = false;
  LatLon _start = _india;
  double _startZoom = 4;
  double _zoom = 4;
  PickerGoTo? _goTo;

  double get _pinZoom => widget.kind == DogKind.street ? 16 : 14;

  @override
  void initState() {
    super.initState();
    _area = TextEditingController(text: widget.initialAreaLabel);
    _city = TextEditingController(text: widget.initialCity);
    final saved = widget.initialCell;
    if (saved != null && saved.length >= kGeohashPrecision) {
      final c = decodeGeohash(saved);
      _point = (lat: c.centreLatitude, lon: c.centreLongitude);
      _status = PickStatus.placed;
      _saved = true;
    } else if (widget.initialAreaLabel.trim().length >= 2) {
      // Edit dog for a dog with an area but no pin: find it now. The city may
      // be missing on older dogs; the area alone is tried then.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_search(cityOptional: true));
      });
    }
    unawaited(_findNearby());
  }

  /// Never asks for permission, and never places a pin.
  Future<void> _findNearby() async {
    final location = ref.read(mapLocationProvider);
    if (await location.access(ask: false) != MapAccess.granted) return;
    final p = await location.roughPosition();
    if (p == null || !mounted) return;
    _nearby = p;
    // The map is already up with nothing on it: bring it near.
    if (_mapOpen && _point == null && _goTo == null) _move(p, 12);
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
    _area.dispose();
    _city.dispose();
    super.dispose();
  }

  String? get _cell => _point == null
      ? null
      : encodeGeohash(_point!.lat, _point!.lon,
          precision: widget.kind.pinPrecision);

  String? get _source => switch (_status) {
        PickStatus.found => HomeSource.area,
        PickStatus.placed when _saved => null,
        PickStatus.placed => _here ? HomeSource.here : HomeSource.pin,
        _ => null,
      };

  void _emit() => widget.onChanged(PickedLocation(
        areaLabel: _area.text.trim(),
        city: _city.text.trim(),
        status: _status,
        cell: _cell,
        source: _source,
      ));

  void _set(void Function() change) {
    if (!mounted) return;
    setState(change);
    _emit();
  }

  void _move(LatLon to, double zoom) {
    setState(() => _goTo = (at: to, zoom: zoom, seq: ++_seq));
  }

  bool get _canLookUp =>
      _area.text.trim().length >= 2 && _city.text.trim().length >= 2;

  void _onTextChanged(String _) {
    _timer?.cancel();
    if (!_canLookUp) {
      _lookup++; // drop an answer still on its way
      _set(() {
        _lookupFailed = false;
        // A pin from a lookup goes when its text does; one put by hand stays.
        if (_status != PickStatus.placed) {
          _status = PickStatus.empty;
          _point = null;
        }
      });
      return;
    }
    _emit();
    _timer = Timer(_debounce, _search);
  }

  Future<void> _search({bool cityOptional = false}) async {
    _timer?.cancel();
    final area = _area.text.trim();
    final city = _city.text.trim();
    if (area.length < 2 || (city.length < 2 && !cityOptional)) return;
    final query = city.isEmpty ? area : '$area, $city';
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
      _here = false;
      _saved = false;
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
    final before = _cell;
    _point = centre;
    // Nudging the map inside the same ~20 m cell changes nothing that is saved.
    if (_saved && _cell == before) return;
    _set(() {
      _status = PickStatus.placed;
      _problem = null;
      _here = false;
      _saved = false;
    });
  }

  void _dropPin() {
    setState(() {
      _pinMode = true;
      _problem = null;
    });
    final p = _point ?? _nearby;
    if (p != null) _move(p, _point != null ? _pinZoom : 12);
  }

  Future<void> _withTheDog() async {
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
      _here = true;
      _saved = false;
    });
    _move(at, _pinZoom);
  }

  String get _name {
    final n = widget.dogName?.trim() ?? '';
    return n.isEmpty ? 'the dog' : n;
  }

  String get _hint {
    final zoomedOut = _zoom < minPinZoom;
    final hasArea = _area.text.trim().isNotEmpty;
    final hasCity = _city.text.trim().isNotEmpty;
    return switch (_status) {
      PickStatus.searching => 'Looking for that place…',
      PickStatus.notFound =>
        'We couldn’t find that place. Move the map to put the pin where '
            '$_name ${widget.verb}.',
      PickStatus.found when !hasCity =>
        'Found it. Add the city too, so we know it’s the right one.',
      PickStatus.found => 'Found it. Move the map if the pin is off.',
      PickStatus.placed when _lookupFailed =>
        'We couldn’t find that place, so the pin stays where you put it.',
      PickStatus.placed when _here =>
        'Pinned where you are. Move the map if the pin is off.',
      PickStatus.placed => 'Pin placed. Move the map to change it.',
      PickStatus.empty when _pinMode && zoomedOut =>
        'Zoom in and move the map to where $_name ${widget.verb}.',
      PickStatus.empty when _pinMode => 'Move the map to where $_name ${widget.verb}.',
      PickStatus.empty when hasArea && !hasCity => 'Add the city too.',
      PickStatus.empty => 'Type the area and city where $_name ${widget.verb}.',
    };
  }

  bool get _showMap =>
      _pinMode || _point != null || _status == PickStatus.notFound;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final showMap = _showMap;
    if (showMap && !_mapOpen) {
      // A fresh map starts where it should look; later moves go by _goTo.
      _mapOpen = true;
      final p = _point ?? _nearby;
      _start = p ?? _india;
      _startZoom = _zoom = _point != null ? _pinZoom : (p != null ? 12 : 4);
    }
    final warn = _status == PickStatus.notFound || _problem != null;
    final muted =
        theme.textTheme.bodySmall?.copyWith(color: t.inkMuted, height: 1.4);
    final searching = _status == PickStatus.searching;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('picker-area'),
          controller: _area,
          textInputAction: TextInputAction.next,
          textCapitalization: TextCapitalization.words,
          maxLength: 60,
          decoration: const InputDecoration(
            labelText: 'Area / locality',
            hintText: 'e.g. Indiranagar',
            counterText: '',
          ),
          onChanged: _onTextChanged,
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('picker-city'),
          controller: _city,
          textInputAction: TextInputAction.search,
          textCapitalization: TextCapitalization.words,
          maxLength: 60,
          decoration: InputDecoration(
            labelText: _pinMode || _status == PickStatus.placed
                ? 'City (optional)'
                : 'City',
            hintText: 'e.g. Bengaluru',
            counterText: '',
            suffixIcon: searching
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
                    onPressed: _canLookUp ? _search : null,
                  ),
          ),
          onChanged: _onTextChanged,
          onSubmitted: (_) => _search(),
        ),
        Wrap(
          spacing: 4,
          children: [
            if (!showMap)
              TextButton.icon(
                onPressed: _dropPin,
                icon: Icon(PhosphorIcons.mapPin()),
                label: const Text('Drop a pin instead'),
              ),
            TextButton.icon(
              onPressed: _locating ? null : _withTheDog,
              icon: Icon(PhosphorIcons.crosshair()),
              label: Text(_locating
                  ? 'Finding where you are…'
                  : 'I’m with the dog now'),
            ),
          ],
        ),
        if (showMap) ...[
          const SizedBox(height: 4),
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
                        label:
                            'Map. Move it to put the pin where $_name ${widget.verb}.',
                        child: Builder(builder: (context) {
                          final props = PickerMapProps(
                            start: _start,
                            startZoom: _startZoom,
                            goTo: _goTo,
                            centre: _point,
                            onIdle: _onIdle,
                          );
                          return (widget.mapBuilder ??
                                      ref.read(pickerMapBuilderProvider))
                                  ?.call(props) ??
                              PickerMapView(props);
                        }),
                      ),
                    ),
                    if (_zoom >= minPinZoom)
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
        ],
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
              ? 'The pin marks the spot you choose. Others see a 100 m '
                  'circle around it.'
              : 'The pin marks the spot you choose. Others see a 100 m '
                  'circle around it. You can pin a park they go to instead '
                  'of home.',
          style: muted,
        ),
      ],
    );
  }
}

/// How a dog's place reads in a sentence or a ledger: "Indiranagar,
/// Bengaluru", or "Pinned on the map" for a pin with no words to it.
String placeText(String? area, String? city) {
  final parts = [
    for (final p in [area?.trim() ?? '', city?.trim() ?? ''])
      if (p.isNotEmpty) p,
  ];
  return parts.isEmpty ? 'Pinned on the map' : parts.join(', ');
}
