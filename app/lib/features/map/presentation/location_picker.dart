import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/large_text.dart';
import '../../../core/format/text_limits.dart';
import '../../../core/icons/phosphor_icons.dart';
import '../../../core/location/geohash.dart';
import '../../../core/location/place_trust.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/field_name.dart';
import '../../../core/widgets/notebook/notebook_paper.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../data/map/map_pin.dart';
import '../data/map_location.dart';
import '../data/place_namer.dart';
import '../data/place_search.dart';
import 'map_attribution.dart';
import 'picker_map_view.dart';
import 'place_choices.dart';
import 'place_words_sheet.dart';

/// Whether a dog's words may name its spot ([PlaceNameWords.words]).
bool namesSpot(DogKind? kind, bool onMap) => kind != DogKind.pet && onMap;

/// Where the picker stands.
enum PickStatus {
  /// No place yet.
  empty,

  /// Looking a typed place up.
  searching,

  /// A typed place was found; the pin is there.
  found,

  /// A typed place couldn't be found and there is no pin.
  notFound,

  /// The pin was put by hand, is the person's own position, or is the place
  /// saved before (Edit dog).
  placed,
}

/// What a place picker reports. Only [cell] (and [areaGeohash], its prefix)
/// may be stored; the exact point never leaves the phone (ADR-0026).
@immutable
class PickedLocation {
  const PickedLocation({
    required this.areaLabel,
    required this.status,
    this.city = '',
    this.cell,
    this.source,
    this.placeSource,
    this.found,
    this.wordsByHand = false,
  });

  /// The area or street, as the row shows it; '' if nothing.
  final String areaLabel;

  /// The town or city; '' if nothing.
  final String city;

  final PickStatus status;

  /// The pin's cell: geohash-8 (~38 × 19 m) for both kinds
  /// (`DogKind.pinPrecision`, ADR-0033), or null while there is no pin.
  final String? cell;

  /// The older `homeSource` for the place (`HomeSource`), or null while there
  /// is none or it is still the place saved before.
  final String? source;

  /// How sure the place is (ADR-0047); null as for [source].
  final PlaceSource? placeSource;

  /// What the phone calls the place, when the words come from there: a dog
  /// that turns out to be a pet gets the neighbourhood out of it. Null for
  /// words a person wrote.
  final PlaceName? found;

  /// The person wrote the words.
  final bool wordsByHand;

  /// The same place under other words.
  PickedLocation withWords(PlaceWords words) => PickedLocation(
        areaLabel: words.area,
        city: words.city,
        status: status,
        cell: cell,
        source: source,
        placeSource: placeSource,
        found: found,
        wordsByHand: wordsByHand,
      );

  /// The dog's ~5 km area (`approxLocation.geohash`): the cell's first five
  /// characters.
  String? get areaGeohash => cell?.substring(0, kGeohashPrecision);

  /// The place couldn't be found and there is no pin.
  bool get pinRequired => status == PickStatus.notFound;

  /// The person put the pin themselves.
  bool get placedByHand => status == PickStatus.placed;

  /// A lookup is running.
  bool get busy => status == PickStatus.searching;

  /// A place that can be saved.
  bool get ready => cell != null && !busy;

  @override
  bool operator ==(Object other) =>
      other is PickedLocation &&
      other.areaLabel == areaLabel &&
      other.city == city &&
      other.status == status &&
      other.cell == cell &&
      other.source == source &&
      other.placeSource == placeSource &&
      other.found == found &&
      other.wordsByHand == wordsByHand;

  @override
  int get hashCode => Object.hash(areaLabel, city, status, cell, source,
      placeSource, found, wordsByHand);

  @override
  String toString() => 'PickedLocation($status, ${placeSource?.name})';
}

/// Tests put a stand-in for the MapLibre view here, so a screen that opens
/// the map sheet can be pumped without a map.
final pickerMapBuilderProvider =
    Provider<Widget Function(PickerMapProps props)?>((ref) => null);

/// How a dog's place reads in a sentence or a ledger: "Indiranagar,
/// Bengaluru", or "Pinned on the map" for a pin with no words to it.
String placeText(String? area, String? city) {
  final parts = [
    for (final p in [area?.trim() ?? '', city?.trim() ?? ''])
      if (p.isNotEmpty) p,
  ];
  return parts.isEmpty ? 'Pinned on the map' : parts.join(', ');
}

String _nameOr(String? name) {
  final n = name?.trim() ?? '';
  return n.isEmpty ? 'the dog' : n;
}

// --- The row ------------------------------------------------------------------

/// The trust chip (spec §3.5): `HERE NOW` and `FROM PHOTO` in mint, `PINNED`
/// and `TYPED` in yellow, `CHECK` in tomato.
class TrustChip extends StatelessWidget {
  const TrustChip(this.source, {super.key});

  final PlaceSource source;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final fill = switch (source.tone) {
      TrustTone.sure => t.mint,
      TrustTone.fair => t.highlighter,
      TrustTone.check => t.tomato,
    };
    return Semantics(
      label: 'Place: ${source.chip.toLowerCase()}',
      excludeSemantics: true,
      child: AnimatedContainer(
        key: Key('trust-${source.name}'),
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          source.chip,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontSize: 11, height: 1, color: t.onHighlighter),
        ),
      ),
    );
  }
}

/// Where the dog lives, as one line of the form: a pin glyph's worth of
/// map, the place's name and how sure it is. Tapping it opens the map sheet
/// ([showPlaceSheet]). No live map here: a map inside a scrolling form takes
/// the swipes meant for the form (round 8, R9).
class LocationRow extends StatelessWidget {
  const LocationRow({
    super.key,
    required this.onTap,
    this.dogName,
    this.verb = 'lives',
    this.areaLabel = '',
    this.city = '',
    this.cell,
    this.source,
    this.busy = false,
  });

  final VoidCallback? onTap;
  final String? dogName;
  final String verb;
  final String areaLabel;
  final String city;

  /// The place's cell; null when there is none yet.
  final String? cell;

  /// The trust chip's source; none without a place.
  final PlaceSource? source;

  /// Still finding out where the phone is.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final hasPlace = cell != null;
    final words = hasPlace
        ? placeText(areaLabel, city)
        : busy
            ? 'Finding where you are…'
            : verb == 'lives'
                ? 'Where does ${_nameOr(dogName)} live?'
                : 'Where $verb ${_nameOr(dogName)}?';
    return Semantics(
      button: true,
      label: hasPlace ? 'Where ${_nameOr(dogName)} $verb: $words' : words,
      onTap: onTap,
      excludeSemantics: true,
      // A pencil outline on the grid paper (R9-10), no fill of its own.
      child: PencilBorder(
        seed: 'location-row',
        shape: PencilShape.rect,
        radius: 14,
        width: 1.4,
        child: Material(
          type: MaterialType.transparency,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('location-row'),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  PlaceSnapshot(cell: cell, size: 64),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          words,
                          maxLines: largeText(context) ? null : 2,
                          overflow: largeText(context)
                              ? null
                              : TextOverflow.ellipsis,
                          style: text.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: hasPlace ? t.ink : t.inkMuted,
                          ),
                        ),
                        if (hasPlace && source != null) ...[
                          const SizedBox(height: 6),
                          TrustChip(source!),
                        ],
                      ],
                    ),
                  ),
                  Icon(PhosphorIcons.caretRight(), size: 16, color: t.inkMuted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A drawn thumbnail of a place: a few streets, the 100 m circle and the
/// pin, the streets laid out from the cell so two places look different. No
/// tiles are fetched: the form stays light and works offline.
class PlaceSnapshot extends StatelessWidget {
  const PlaceSnapshot({super.key, this.cell, this.size = 64});

  final String? cell;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    // Outlined in pencil (R9-10): drawn over the thumbnail's edge, so the
    // streets inside are untouched.
    return CustomPaint(
      foregroundPainter: PencilPainter(
        seed: 'place-snapshot-${cell ?? ''}',
        color: t.inkMuted,
        shape: PencilShape.rect,
        radius: 9,
        width: 1.2,
        passes: 1,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: SizedBox.square(
          dimension: size,
          child: CustomPaint(
            key: const Key('place-snapshot'),
            painter: _SnapshotPainter(
              cell: cell,
              land: Color.alphaBlend(t.rule.withValues(alpha: 0.35), t.paper),
              road: t.raised,
              circle: t.highlighter,
              pin: t.ink,
              halo: t.paper,
              muted: t.inkMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _SnapshotPainter extends CustomPainter {
  _SnapshotPainter({
    required this.cell,
    required this.land,
    required this.road,
    required this.circle,
    required this.pin,
    required this.halo,
    required this.muted,
  });

  final String? cell;
  final Color land, road, circle, pin, halo, muted;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.drawRect(Offset.zero & size, Paint()..color = land);
    final c = Offset(w / 2, h / 2);
    final cell = this.cell;
    if (cell == null) {
      canvas.drawCircle(c, w * 0.12, Paint()..color = muted.withValues(alpha: 0.5));
      return;
    }
    // Three streets from the cell's last characters: the same place always
    // draws the same.
    final seed = cell.codeUnits.fold<int>(7, (a, b) => (a * 31 + b) & 0x7fffffff);
    final rnd = math.Random(seed);
    final roads = Paint()
      ..color = road
      ..strokeWidth = w * 0.08
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < 3; i++) {
      final angle = rnd.nextDouble() * math.pi;
      final off = (rnd.nextDouble() - 0.5) * w * 0.7;
      final dir = Offset(math.cos(angle), math.sin(angle));
      final normal = Offset(-dir.dy, dir.dx) * off;
      canvas.drawLine(c + normal - dir * w, c + normal + dir * w, roads);
    }
    final r = w * 0.2;
    canvas.drawCircle(c, r, Paint()..color = circle.withValues(alpha: 0.25));
    canvas.drawCircle(
        c,
        r,
        Paint()
          ..color = circle
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
    canvas.drawCircle(c, w * 0.055 + 1.5, Paint()..color = halo);
    canvas.drawCircle(c, w * 0.055, Paint()..color = pin);
  }

  @override
  bool shouldRepaint(_SnapshotPainter old) =>
      old.cell != cell || old.land != land || old.pin != pin;
}

/// The one question a conflict asks, under the location row, never as a
/// dialog (spec §3.5): "Photo taken in Havelock Island. Does Tim live
/// there?" [Havelock Island] [Delhi]. One tap answers it.
class PlaceQuestion extends StatelessWidget {
  const PlaceQuestion({
    super.key,
    required this.photoPlace,
    required this.otherPlace,
    required this.dogName,
    required this.onAnswer,
  });

  /// The name of the place the photo was taken in (the one asked about).
  final String photoPlace;

  /// The name of the place shown in the row.
  final String otherPlace;
  final String? dogName;

  /// True: the dog lives at [photoPlace].
  final ValueChanged<bool> onAnswer;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    Widget button(String label, bool photo) {
      final style = photo
          ? OutlinedButton.styleFrom(
              foregroundColor: t.ink,
              side: BorderSide(color: t.ink, width: 1.5),
            )
          : OutlinedButton.styleFrom(
              backgroundColor: t.highlighter,
              foregroundColor: t.onHighlighter,
              side: BorderSide(color: t.highlighter, width: 1.5),
            );
      return Expanded(
        child: OutlinedButton(
          key: Key(photo ? 'place-answer-photo' : 'place-answer-other'),
          style: style.copyWith(
            minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
            shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10))),
          ),
          onPressed: () {
            Haptics.selection();
            onAnswer(photo);
          },
          child: Text(label,
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      );
    }

    return Container(
      key: const Key('place-question'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: t.raised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: t.tomato, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(children: [
              const TextSpan(text: 'Photo taken in '),
              TextSpan(
                  text: photoPlace,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              TextSpan(text: '. Does ${_nameOr(dogName)} live there?'),
            ]),
            style: text.bodyLarge?.copyWith(height: 1.35),
          ),
          const SizedBox(height: 10),
          Row(children: [
            button(photoPlace, true),
            const SizedBox(width: 8),
            button(otherPlace, false),
          ]),
        ],
      ),
    );
  }
}

// --- The map sheet --------------------------------------------------------------

/// Opens the full-screen map sheet on its own route (spec §3.5) and returns
/// the place chosen there, or null on Cancel. It starts on [startCell] when
/// there is one; [startSource] is what that place's chip says until the
/// person moves it.
Future<PickedLocation?> showPlaceSheet(
  BuildContext context, {
  required DogKind kind,
  String? dogName,
  String verb = 'lives',
  String? startCell,
  PlaceSource? startSource,
  String startArea = '',
  String startCity = '',
  PlaceName? startFound,
  bool startByHand = false,
  bool onMap = true,
  Widget Function(PickerMapProps props)? mapBuilder,
}) =>
    Navigator.of(context, rootNavigator: true).push<PickedLocation>(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (_) => NotebookPaper(
          child: PlaceSheet(
            kind: kind,
            dogName: dogName,
            verb: verb,
            startCell: startCell,
            startSource: startSource,
            startArea: startArea,
            startCity: startCity,
            startFound: startFound,
            startByHand: startByHand,
            onMap: onMap,
            mapBuilder: mapBuilder,
          ),
        ),
      ),
    );

/// The map sheet: a search field (`Area or street`), the map with every
/// gesture, a fixed centre pin the map moves under, the 100 m circle, `Use my
/// location`, and `Cancel` / `Done`. The trust chip follows what the person
/// does: a pin moved by hand is `PINNED`, a place only searched is `TYPED`,
/// their own sharp position is `HERE NOW`.
class PlaceSheet extends ConsumerStatefulWidget {
  const PlaceSheet({
    super.key,
    required this.kind,
    this.dogName,
    this.verb = 'lives',
    this.startCell,
    this.startSource,
    this.startArea = '',
    this.startCity = '',
    this.startFound,
    this.startByHand = false,
    this.onMap = true,
    this.mapBuilder,
  });

  /// Where the words it starts with come from, as for [PickedLocation.found]
  /// and [PickedLocation.wordsByHand].
  final PlaceName? startFound;
  final bool startByHand;

  final DogKind kind;
  final String? dogName;
  final String verb;

  /// The dog is on the map, or is being put there.
  final bool onMap;
  final String? startCell;
  final PlaceSource? startSource;
  final String startArea;
  final String startCity;

  @visibleForTesting
  final Widget Function(PickerMapProps props)? mapBuilder;

  @override
  ConsumerState<PlaceSheet> createState() => _PlaceSheetState();
}

class _PlaceSheetState extends ConsumerState<PlaceSheet> {
  /// From this zoom in the centre pin counts.
  static const minPinZoom = 13.0;
  static const _india = (lat: 22.5, lon: 79.0);

  /// A pin moved less than this is still at the place its words name.
  static const _samePlaceMetres = 300.0;

  final _search = TextEditingController();
  int _seq = 0;
  int _lookup = 0;
  int _naming = 0;

  LatLon? _point;
  PlaceSource? _source;
  String _area = '';
  String _city = '';

  /// What the phone calls the place, while the words are its own.
  PlaceName? _found;

  /// Where the words belong. A pin moved away from there loses them, also
  /// when the phone has no new ones: no words are better than wrong ones.
  LatLon? _wordsAt;

  /// The person wrote the words: a nudge of the pin keeps them.
  bool _wordsByHand = false;

  /// The lookup of the pin's name that is running.
  Future<void>? _nameLookup;
  bool _closing = false;
  bool _searching = false;

  /// What the last search ([_asked]) found, until one is chosen.
  FoundPlaces? _choices;
  String _asked = '';

  /// The middle of the map, once it has stood still.
  LatLon? _centre;
  bool _locating = false;
  int _locatings = 0;
  String? _problem;

  late LatLon _start;
  late double _startZoom;
  late double _zoom;
  PickerGoTo? _goTo;

  double get _pinZoom => widget.kind == DogKind.street ? 16 : 14;

  @override
  void initState() {
    super.initState();
    _area = widget.startArea.trim();
    _city = widget.startCity.trim();
    final cell = widget.startCell;
    if (cell != null && cell.length >= kGeohashPrecision) {
      final c = decodeGeohash(cell);
      _point = (lat: c.centreLatitude, lon: c.centreLongitude);
      _source = widget.startSource;
      _wordsAt = _point;
      _found = widget.startFound;
      _wordsByHand = widget.startByHand;
      _start = _point!;
      _startZoom = _zoom = _pinZoom;
    } else {
      _start = _india;
      _startZoom = _zoom = 4;
      final words = [_area, _city].where((w) => w.isNotEmpty).join(', ');
      if (_city.isNotEmpty) {
        // A place named before but never pinned: look it up, for the person
        // to keep or move.
        _search.text = words;
        WidgetsBinding.instance
            .addPostFrameCallback((_) => unawaited(_find(words)));
      } else {
        unawaited(_findNearby());
      }
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Never asks for permission and never places a pin: only where the map
  /// starts looking.
  Future<void> _findNearby() async {
    final location = ref.read(mapLocationProvider);
    if (await location.access(ask: false) != MapAccess.granted) return;
    final p = await location.roughPosition();
    if (p == null || !mounted || _point != null || _goTo != null) return;
    _move(p, 12);
  }

  void _move(LatLon to, double zoom) =>
      setState(() => _goTo = (at: to, zoom: zoom, seq: ++_seq));

  /// The pin's cell. [_point] is only set by a search, the person's own
  /// position or a move at [minPinZoom] or closer.
  String? get _cell => _point == null
      ? null
      : encodeGeohash(_point!.lat, _point!.lon,
          precision: widget.kind.pinPrecision);

  /// Where to search first: around the middle of the map once it shows about
  /// a city, also when the pin is elsewhere. Further out, around the pin.
  LatLon? get _around => _zoom >= 9 ? _centre ?? _point : _point;

  Future<void> _find(String query) async {
    final q = query.trim();
    if (q.length < 2) return;
    final token = ++_lookup;
    setState(() {
      _searching = true;
      _problem = null;
      _choices = null;
    });
    FoundPlaces? found;
    try {
      found = await ref.read(placeSearchProvider).find(q, near: _around);
    } on Object {
      // Said below.
    }
    if (!mounted || token != _lookup) return;
    setState(() {
      _searching = false;
      if (found == null) {
        _problem = 'Couldn’t search. Check your connection and try again.';
      } else if (found.places.isEmpty) {
        _problem = 'Couldn’t find “$q”. Try the name of the area or of '
            'something close by.';
      } else {
        _asked = q;
        _choices = found;
      }
    });
    if (_problem != null) Haptics.error();
  }

  /// A place from the list: the pin goes there, and the dog's place is called
  /// so. A pet's is called after the neighbourhood around it, which the phone
  /// is asked for.
  void _choose(FoundPlace place) {
    Haptics.light();
    FocusManager.instance.primaryFocus?.unfocus();
    _dropSearch();
    _dropNaming();
    setState(() {
      _point = place.at;
      _source = PlaceSource.typed;
      _wordsAt = place.at;
      _wordsByHand = false;
      _call(nameOfChosen(place, null));
      _nameLookup = _askName(place.at, _naming, chosen: place);
    });
    _move(place.at, _pinZoom);
  }

  /// Takes [name]'s words, as exact as this dog's may be.
  void _call(PlaceName name) {
    final words = name.words(exact: namesSpot(widget.kind, widget.onMap));
    _found = name;
    _area = words.area;
    _city = words.city;
  }

  /// The person chose the place another way: a search still running is over,
  /// and its answer must not move the pin.
  void _dropSearch() {
    _lookup++;
    _searching = false;
    _choices = null;
    _problem = null;
    _locatings++;
    _locating = false;
  }

  Future<void> _useMyLocation() async {
    final token = ++_locatings;
    setState(() {
      _locating = true;
      _problem = null;
    });
    final fix = await ref.read(mapLocationProvider).pinCell(widget.kind);
    // Meanwhile the person chose a place, or put the pin by hand.
    if (!mounted || _closing || token != _locatings) return;
    setState(() => _locating = false);
    final cell = fix.cell;
    if (cell == null) {
      Haptics.error();
      setState(() => _problem = pinProblemText(fix.problem!));
      return;
    }
    final c = decodeGeohash(cell);
    final at = (lat: c.centreLatitude, lon: c.centreLongitude);
    _dropSearch();
    setState(() {
      _point = at;
      // A street dog's fix is only given within 100 m (MapLocation.pinCell);
      // a pet's may be rougher, and the person vouches for it instead.
      _source = widget.kind == DogKind.street
          ? PlaceSource.here
          : PlaceSource.pinned;
    });
    _move(at, _pinZoom);
    _name(at);
  }

  void _onIdle(LatLon centre, double zoom) {
    if (!mounted || _closing) return;
    setState(() => _zoom = zoom);
    _centre = centre;
    final p = _point;
    // The camera arriving where the sheet sent it is not a move by hand.
    if (p != null &&
        (p.lat - centre.lat).abs() < 1e-4 &&
        (p.lon - centre.lon).abs() < 1e-4) {
      return;
    }
    if (zoom < minPinZoom) return;
    final before = _cell;
    _point = centre;
    // Nudging the map inside the same ~20 m cell changes nothing.
    if (before != null && _cell == before) return;
    if (_source != PlaceSource.pinned) Haptics.selection();
    _dropSearch();
    setState(() {
      _source = PlaceSource.pinned;
      _problem = null;
    });
    _name(centre);
  }

  /// A lookup still running is over: its words must not replace newer ones.
  void _dropNaming() {
    _naming++;
    _nameLookup = null;
  }

  /// Names the pin's place on the phone, for the row's words.
  void _name(LatLon at) {
    final from = _wordsAt;
    final moved = from == null || placeMetres(from, at) > _samePlaceMetres;
    if (_wordsByHand && !moved) return;
    _dropNaming();
    setState(() {
      if (moved) {
        _area = _city = '';
        _wordsAt = null;
        _wordsByHand = false;
        _found = null;
      }
      _nameLookup = _askName(at, _naming);
    });
  }

  Future<void> _askName(LatLon at, int token, {FoundPlace? chosen}) async {
    final name = await ref.read(placeNamerProvider).nameOf(at.lat, at.lon);
    if (!mounted || token != _naming) return;
    setState(() {
      _nameLookup = null;
      if (name == null) return;
      _call(chosen == null ? name : nameOfChosen(chosen, name));
      _wordsAt = at;
    });
  }

  /// Other words for the place, the pin untouched.
  Future<void> _editWords() async {
    final at = _point;
    if (at == null) return;
    final words = await showPlaceWordsSheet(context,
        kind: widget.kind, area: _area, city: _city);
    if (words == null || !mounted) return;
    setState(() {
      _dropNaming();
      _found = null;
      _area = words.area;
      _city = words.city;
      _wordsAt = at;
      _wordsByHand = true;
    });
  }

  Future<void> _done() async {
    if (_cell == null || _closing) return;
    Haptics.light();
    final lookup = _nameLookup;
    if (lookup != null) {
      // The pin's name is on its way. With no signal it may never come. Until
      // then nothing here can be tapped or moved.
      setState(() => _closing = true);
      await lookup.timeout(const Duration(seconds: 5), onTimeout: () {});
      if (!mounted) return;
      if (!(ModalRoute.of(context)?.isCurrent ?? true)) {
        setState(() => _closing = false);
        return;
      }
    }
    final cell = _cell!;
    final source = _source;
    Navigator.of(context).pop(PickedLocation(
      areaLabel: clampRunes(_area, kMaxPlaceLength),
      city: clampRunes(_city, kMaxPlaceLength),
      status: source == PlaceSource.typed ? PickStatus.found : PickStatus.placed,
      cell: cell,
      source: source?.legacyHomeSource,
      placeSource: source,
      found: _found,
      wordsByHand: _wordsByHand,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final name = _nameOr(widget.dogName);
    final canDone = _cell != null && !_searching && !_closing;
    final props = PickerMapProps(
      start: _start,
      startZoom: _startZoom,
      goTo: _goTo,
      centre: _cell == null ? null : _point,
      onIdle: _onIdle,
    );
    final map = (widget.mapBuilder ?? ref.read(pickerMapBuilderProvider))
            ?.call(props) ??
        PickerMapView(props);
    return Scaffold(
      backgroundColor: t.paper,
      resizeToAvoidBottomInset: false,
      body: AbsorbPointer(absorbing: _closing, child: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              label: 'Map. Move it to put the pin where $name ${widget.verb}.',
              child: map,
            ),
          ),
          if (_zoom >= minPinZoom || _point != null)
            IgnorePointer(
              child: Center(
                // The pin's tip sits on the centre.
                child: Transform.translate(
                  offset: const Offset(0, -20),
                  child: Icon(PhosphorIcons.mapPin(),
                      key: const Key('picker-pin'), size: 40, color: t.ink),
                ),
              ),
            ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.7, 1],
                  colors: [t.paper, t.paper.withValues(alpha: 0)],
                ),
              ),
              // The words grow only so far that the middle of the map, where
              // the pin goes, stays in view.
              child: MediaQuery.withClampedTextScaling(maxScaleFactor: 2, child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 44,
                        child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: Row(
                          children: [
                            CupertinoButton(
                              key: const Key('place-cancel'),
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              onPressed: () => Navigator.of(context).pop(),
                              child: Text('Cancel',
                                  style: text.bodyLarge?.copyWith(color: t.ink)),
                            ),
                            const Spacer(),
                            if (_source != null && _point != null)
                              TrustChip(_source!),
                            const Spacer(),
                            CupertinoButton(
                              key: const Key('place-done'),
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              onPressed: canDone ? _done : null,
                              child: Text('Done',
                                  style: text.bodyLarge?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: canDone ? t.ink : t.inkMuted)),
                            ),
                          ],
                        )),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
                        child: FieldName('Area or street', hintedBy: _search, child: TextField(
                          key: const Key('place-search'),
                          controller: _search,
                          textInputAction: TextInputAction.search,
                          textCapitalization: TextCapitalization.words,
                          maxLength: 80,
                          decoration: InputDecoration(
                            hintText: 'Area or street',
                            counterText: '',
                            filled: true,
                            fillColor: t.raised,
                            prefixIcon:
                                Icon(PhosphorIcons.magnifyingGlass(), size: 18),
                            suffixIcon: _searching
                                ? const Padding(
                                    padding: EdgeInsets.all(13),
                                    child: SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    ),
                                  )
                                : null,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: t.rule),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: t.rule),
                            ),
                          ),
                          onSubmitted: _find,
                          // Other words: neither the old list nor a search
                          // still running answers them.
                          onChanged: (_) {
                            if (_searching ||
                                _choices != null ||
                                _problem != null) {
                              setState(() {
                                _lookup++;
                                _searching = false;
                                _choices = null;
                                _problem = null;
                              });
                            }
                          },
                        )),
                      ),
                      if (_choices case final found?)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                          child: PlaceChoices(
                              found: found, text: _asked, onChosen: _choose),
                        ),
                      if (_problem != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                          child: Text(_problem!,
                              key: const Key('place-problem'),
                              style: text.bodyMedium
                                  ?.copyWith(color: t.tomatoInk)),
                        )
                      else if (_point == null && _zoom < minPinZoom)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                          child: Text(
                              'Zoom in to where $name ${widget.verb}.',
                              style:
                                  text.bodyMedium?.copyWith(color: t.inkMuted)),
                        ),
                    ],
                  ),
                ),
              )),
            ),
          ),
          // The map's credit wraps at large text sizes: the button stands on
          // top of it.
          Positioned(
            left: 8,
            right: 8,
            bottom: 4 + MediaQuery.paddingOf(context).bottom,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Not while the list is open: these are the old place's words.
                if (_cell != null && !_searching && _choices == null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.6,
                      child: _PlaceWordsRow(
                        words: _area.isEmpty && _city.isEmpty
                            ? null
                            : placeText(_area, _city),
                        looking: _nameLookup != null,
                        onTap: _editWords,
                      ),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6, bottom: 1),
                    child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.6, child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Material(
                        color: t.raised,
                        elevation: 3,
                        shape: const StadiumBorder(),
                        child: InkWell(
                          key: const Key('place-use-my-location'),
                          customBorder: const StadiumBorder(),
                          onTap: _locating ? null : _useMyLocation,
                          child: SizedBox(
                            height: 44,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(PhosphorIcons.crosshair(),
                                      size: 18, color: t.ink),
                                  const SizedBox(width: 8),
                                  Text(_locating ? 'Finding you…' : 'Use my location',
                                      style: text.bodyLarge?.copyWith(
                                          fontWeight: FontWeight.w600, color: t.ink)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    )),
                  ),
                ),
                const MapAttribution(),
              ],
            ),
          ),
        ],
      )),
    );
  }
}

/// The words for the pin's place, over the map: a tap changes them and leaves
/// the pin alone.
class _PlaceWordsRow extends StatelessWidget {
  const _PlaceWordsRow(
      {required this.words, required this.looking, required this.onTap});

  /// Null while the place has none.
  final String? words;
  final bool looking;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final shown =
        words ?? (looking ? 'Finding the name…' : 'Give this place a name');
    return Semantics(
      button: true,
      label: words == null ? shown : 'This place is called $words',
      hint: 'Changes the words, not the pin',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: t.raised,
        elevation: 3,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('place-words'),
          onTap: onTap,
          child: PencilBorder(
            seed: 'place-words',
            shape: PencilShape.rect,
            radius: 12,
            width: 1.4,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        shown,
                        maxLines: largeText(context) ? null : 2,
                        overflow:
                            largeText(context) ? null : TextOverflow.ellipsis,
                        style: text.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: words == null ? t.inkMuted : t.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Icon(PhosphorIcons.pencilSimple(),
                        size: 18, color: t.ink),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --- The picker (Edit dog, Check home) --------------------------------------------

/// Where a dog lives, for screens outside Add dog (Edit dog, Check home, the
/// map pin): a [LocationRow] over its own place that opens the map sheet and
/// reports what the person chose there.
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
    this.initialSource,
    this.initialFound,
    this.initialByHand = false,
    this.onMap = true,
    this.mapBuilder,
  });

  /// Where the initial words come from, as for [PickedLocation.found] and
  /// [PickedLocation.wordsByHand].
  final PlaceName? initialFound;
  final bool initialByHand;

  /// The dog is on the map: a street dog's words then name its spot.
  final bool onMap;

  /// Decides the stored precision. When it changes, [onChanged] reports the
  /// pin again at the new precision.
  final DogKind kind;

  final ValueChanged<PickedLocation> onChanged;

  /// For the words ("Where does Fofo live?"); "the dog" if null or empty.
  final String? dogName;

  /// What the dog does at the place: "where Fofo [verb]".
  final String verb;

  final String initialAreaLabel;
  final String initialCity;

  /// A cell saved before (Edit dog): the row shows it and the sheet starts
  /// there.
  final String? initialCell;

  /// How sure that saved place is, for its chip.
  final PlaceSource? initialSource;

  @visibleForTesting
  final Widget Function(PickerMapProps props)? mapBuilder;

  @override
  ConsumerState<LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends ConsumerState<LocationPicker> {
  late String _area = widget.initialAreaLabel.trim();
  late String _city = widget.initialCity.trim();
  late String? _cell = widget.initialCell;
  late PlaceSource? _source = widget.initialSource;
  late PlaceName? _found = widget.initialFound;
  late bool _byHand = widget.initialByHand;
  PickedLocation? _picked;

  @override
  void didUpdateWidget(LocationPicker old) {
    super.didUpdateWidget(old);
    if (old.initialAreaLabel != widget.initialAreaLabel ||
        old.initialCity != widget.initialCity) {
      // The parent changed the words (another kind), or repeats the ones just
      // picked here.
      _area = widget.initialAreaLabel.trim();
      _city = widget.initialCity.trim();
      _picked = _picked?.withWords((area: _area, city: _city));
    }
    final picked = _picked;
    if (old.kind != widget.kind && picked != null) {
      // After the frame: the parent is mid-build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onChanged(picked);
      });
    }
  }

  Future<void> _open() async {
    final picked = await showPlaceSheet(
      context,
      kind: widget.kind,
      dogName: widget.dogName,
      verb: widget.verb,
      startCell: _cell,
      startSource: _source,
      startArea: _area,
      startCity: _city,
      startFound: _found,
      startByHand: _byHand,
      onMap: widget.onMap,
      mapBuilder: widget.mapBuilder,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _picked = picked;
      _area = picked.areaLabel;
      _city = picked.city;
      _cell = picked.cell;
      _source = picked.placeSource;
      _found = picked.found;
      _byHand = picked.wordsByHand;
    });
    widget.onChanged(picked);
  }

  @override
  Widget build(BuildContext context) => LocationRow(
        onTap: _open,
        dogName: widget.dogName,
        verb: widget.verb,
        areaLabel: clampRunes(_area, kMaxPlaceLength),
        city: clampRunes(_city, kMaxPlaceLength),
        cell: _cell,
        source: _cell == null ? null : _source,
      );
}
