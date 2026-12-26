import 'dart:async';
import 'dart:math' as math;

import 'package:app_settings/app_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';
import '../../dog_profile/presentation/dog_profile_screen.dart';
import '../application/dog_walk.dart';
import '../application/walk_picks.dart';
import '../data/map_location.dart';
import '../data/pin_cache.dart';
import 'dog_map_view.dart';
import 'dog_sheet.dart';
import 'map_attribution.dart';
import '../../shell/application/tab_reset.dart';
import '../../shell/presentation/main_shell.dart';

/// Which maps app takes the walk's directions.
bool get _appleMaps =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
String get _mapsApp => _appleMaps ? 'Apple Maps' : 'Google Maps';

/// Google Maps in a phone's browser takes three waypoints, its app nine. A
/// longer walk opens only in the app, so no stop is dropped without a word;
/// without the app the person is told it couldn't open.
@visibleForTesting
LaunchMode walkLaunchMode(int stops, {required bool apple}) =>
    !apple && stops > 4
        ? LaunchMode.externalNonBrowserApplication
        : LaunchMode.externalApplication;

/// The dog map ([ADR-0023]): the dogs around you, street dogs by their street,
/// pets by their area if their owner chose to show it.
///
/// Location is asked for the first time this screen opens, not at launch.
/// Your position only centres the map, draws your dot and starts a dog walk;
/// it stays on the phone.
///
/// The dog walk ([ADR-0028]): add street dogs from their sheets, and the map
/// orders them into a short walk from where you are, draws it as a trail of
/// paw stamps and hands turn-by-turn directions to Apple Maps (iPhone) or
/// Google Maps (Android).
/// Draws the map. The app's is MapLibre's platform view; widget tests that
/// open the Map tab put a stand-in here (the map shows without location since
/// M17, so a test can't avoid it by denying location).
final dogMapBuilderProvider =
    Provider<Widget Function(DogMapProps props)>((ref) => DogMapView.new);

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({
    this.mapBuilder,
    this.clock,
    @visibleForTesting this.sheetBodyBuilder,
    @visibleForTesting this.openUrl,
    super.key,
  });

  /// Stands in for the MapLibre view in tests.
  final Widget Function(DogMapProps props)? mapBuilder;

  final DateTime Function()? clock;

  /// Tests swap the profile in the sheet (it reads Firestore) for a stand-in.
  final Widget Function(String dogId, ScrollController controller)?
      sheetBodyBuilder;

  /// Opens the maps app; tests watch the link instead.
  final Future<bool> Function(Uri url)? openUrl;

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

enum _PinsState { finding, idle, loading, tooWide, failed, ready }

class _MapScreenState extends ConsumerState<MapScreen>
    with WidgetsBindingObserver {
  static const _startZoom = 15.0;

  /// Where the map opens with no fix: all of India, zoomed out.
  static const _india = (lat: 22.5, lon: 79.0);

  MapAccess? _access;
  ({double lat, double lon})? _start;
  bool _noFix = false;
  bool _mapReady = false;

  /// The dog whose profile is open in the sheet, and its name from the pin.
  ({String id, String name})? _open;

  /// Every pin loaded this session, by the prefixes that held them (reads
  /// budget: see [PinCache]). Shared with the rest of the app, so a dog
  /// removed anywhere leaves the map.
  late final PinCache _cache;

  /// [PinCache.changes] as of the last query.
  int _changes = 0;
  List<MapPin> _pinList = const [];

  /// Dogs picked for a walk, in the order they were added.
  List<String> get _walkIds => ref.read(walkPicksProvider);

  /// The planned walk, once asked for; replanned as dogs are added or taken
  /// off.
  DogWalk? _walk;
  bool _planning = false;

  /// The strip and the walk's card over the map: how much they cover.
  final _topKey = GlobalKey();

  /// No fix when the walk was planned: it starts at the first dog.
  bool _walkFromDog = false;

  /// The time the pins on the map were judged against (fresh or faded). Set
  /// when they load, so a rebuild doesn't redraw them.
  DateTime _drawnAt = DateTime(0);
  MapViewport? _viewport;
  _PinsState _state = _PinsState.idle;
  int _load = 0;

  /// Goes up when the Map tab is tapped again: the map flies home.
  int _recentre = 0;

  /// The Map tab tapped while showing (round 5): the sheet closes and the
  /// map goes back to where you are. A planned walk stays: it is the
  /// person's own picks, and Clear is one tap away.
  void _onTabReset() {
    if (!mounted) return;
    // Allowed, but no fix came when the map opened: look again and fly there
    // once one comes, rather than out to all of India.
    final lookAgain = _noFix && _access == MapAccess.granted;
    setState(() {
      _open = null;
      if (!lookAgain) _recentre++;
    });
    if (lookAgain) unawaited(_checkAccess(ask: false));
  }

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cache = ref.read(pinCacheProvider)..addListener(_onCacheChanged);
    _pinList = List.unmodifiable(_cache.pins);
    if (_pinList.isNotEmpty) _drawnAt = _now();
    // Dogs picked before, on this map or in the list: one may be gone since.
    scheduleMicrotask(() {
      if (mounted) setState(_checkWalk);
    });
    unawaited(_checkAccess(ask: true));
  }

  @override
  void dispose() {
    _cache.removeListener(_onCacheChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// A dog was taken off the map (removed here, or found archived or gone):
  /// its pin, its sheet and its place on the walk go with it. Or one was
  /// added or changed on this phone: its pin is read again.
  void _onCacheChanged() {
    if (!mounted) return;
    setState(() {
      _pinList = List.unmodifiable(_cache.pins);
      if (_open case final open? when _cache.forgot(open.id)) _open = null;
      _checkWalk();
    });
    // Changed on this phone: the map has no stop of its own to ask at, since
    // the person was on another page.
    if (_viewport case final v? when _cache.changes != _changes) {
      unawaited(_onIdle(v));
    }
  }

  // Coming back from Settings: look again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _access != MapAccess.granted) {
      unawaited(_checkAccess(ask: false));
    }
  }

  Future<void> _checkAccess({required bool ask}) async {
    final location = ref.read(mapLocationProvider);
    final access = await location.access(ask: ask);
    if (!mounted) return;
    // Without location the map still opens, over all of India: pins are
    // public, and only "near you" needs a fix (M17).
    setState(() {
      _access = access;
      if (access != MapAccess.granted) {
        _start ??= _india;
        _noFix = true;
      }
    });
    if (access == MapAccess.granted && (_start == null || _noFix)) {
      final at = await location.roughPosition();
      if (!mounted) return;
      setState(() {
        // Allowed later, from Settings: the open map flies to the person.
        if (_start != null && at != null) _recentre++;
        _start = at ?? _start ?? _india;
        _noFix = at == null;
      });
    }
  }

  Future<void> _onIdle(MapViewport v) async {
    if (!mounted) return;
    _viewport = v;
    // Every stop counts, one that asks nothing too: an earlier, slower query
    // must not put its answer over the strip for where the map is now.
    final load = ++_load;
    final changes = _changes = _cache.changes;
    final cells = _cache.cellsFor(
        (south: v.south, west: v.west, north: v.north, east: v.east));
    if (cells == null) {
      setState(() => _state = _PinsState.tooWide);
      return;
    }
    final now = _now();
    final stale = _cache.toLoad(cells, now);
    if (stale.isEmpty) {
      setState(() => _state = _PinsState.ready);
      return;
    }
    setState(() => _state = _PinsState.loading);
    final repo = ref.read(mapPinRepositoryProvider);
    try {
      final results = await Future.wait(stale.map(repo.pinsIn));
      // From before a change made here: the map has asked again since.
      if (!mounted || changes != _cache.changes) return;
      for (var i = 0; i < stale.length; i++) {
        _cache.put(stale[i], results[i], now);
      }
      setState(() {
        _pinList = List.unmodifiable(_cache.pins);
        _checkWalk();
        _drawnAt = now;
        if (load == _load) _state = _PinsState.ready;
      });
    } catch (_) {
      if (mounted && load == _load) {
        setState(() => _state = _PinsState.failed);
      }
    }
  }

  void _retry() {
    final v = _viewport;
    if (v == null) return;
    _cache.expire();
    unawaited(_onIdle(v));
  }

  void _openSheet(String dogId) {
    final pin = _pinList.where((p) => p.dogId == dogId).firstOrNull;
    setState(() => _open = (id: dogId, name: pin?.name ?? ''));
  }

  void _closeSheet() {
    if (mounted && _open != null) setState(() => _open = null);
  }

  /// The open dog turned out archived or deleted (the copy loaded earlier
  /// was stale): off the map it goes, and the map says so.
  void _watchOpenDog(String dogId, String name) {
    // Watched (not listened to) so an answer already cached counts too.
    if (ref.watch(dogByIdProvider(dogId))
        case AsyncData(:final value)
        when value == null || value.status != 'active') {
      // Not during build: forgetting rebuilds the map.
      scheduleMicrotask(() {
        if (!mounted || _cache.forgot(dogId)) return;
        _cache.forget(dogId);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(name.isEmpty
              ? 'That dog isn’t on the map any more.'
              : '$name isn’t on the map any more.'),
        ));
      });
    }
  }

  MapPin? _pinOf(String dogId) =>
      _pinList.where((p) => p.dogId == dogId).firstOrNull;

  List<WalkStop> get _walkStops => [
        for (final id in _walkIds)
          if (_pinOf(id) case final pin?) WalkStop.fromPin(pin),
      ];

  /// The pins changed: a dog without one, or a pet by now, is no stop, and
  /// the walk leads to where the others are now.
  void _checkWalk() {
    if (_walkIds.isEmpty) return;
    ref.read(walkPicksProvider.notifier).keepWhere((id) {
      final pin = _pinOf(id);
      return pin != null && pin.kind != DogKind.pet;
    });
    _replan();
  }

  /// Orders the walk again from the same start, after a change of dogs.
  void _replan() {
    final walk = _walk;
    if (walk == null) return;
    final stops = _walkStops;
    _walk = stops.isEmpty ? null : DogWalk.plan(walk.start, stops);
  }

  void _toggleWalk(String dogId) {
    if (!ref.read(walkPicksProvider.notifier).toggle(dogId)) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text(kWalkFull)));
      return;
    }
    setState(_replan);
  }

  Future<void> _planWalk() async {
    if (_walkIds.isEmpty || _planning) return;
    setState(() => _planning = true);
    // Your rough position, for the order only: held here, never stored.
    final here = await ref.read(mapLocationProvider).roughPosition();
    if (!mounted) return;
    setState(() {
      _planning = false;
      final stops = _walkStops;
      if (stops.isEmpty) return;
      _walkFromDog = here == null;
      _walk = DogWalk.plan(here ?? stops.first.at, stops);
    });
  }

  void _clearWalk() {
    ref.read(walkPicksProvider.notifier).clear();
    setState(() => _walk = null);
  }

  Future<void> _openInMaps() async {
    final walk = _walk;
    if (walk == null) return;
    final open = widget.openUrl ??
        ((Uri url) => launchUrl(url,
            mode: walkLaunchMode(walk.stops.length, apple: _appleMaps)));
    final messenger = ScaffoldMessenger.maybeOf(context);
    var ok = false;
    try {
      ok = await open(_appleMaps ? walk.appleMapsUri() : walk.googleMapsUri());
    } catch (_) {
      ok = false;
    }
    if (!ok) {
      messenger?.showSnackBar(SnackBar(
        content: Text('Couldn’t open $_mapsApp. The walk is still drawn '
            'on this map.'),
      ));
    }
  }

  /// The line under the dog's name in its sheet: on or off the walk.
  Widget? _walkAction(String dogId) {
    final pin = _pinOf(dogId);
    if (pin == null) return null;
    if (pin.kind == DogKind.pet) {
      final t = context.snout;
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          'Pets aren’t walk stops: their pin is the area they live in, '
          'not a street.',
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: t.inkMuted),
        ),
      );
    }
    final on = _walkIds.contains(dogId);
    return TextButton.icon(
      key: const Key('walk-toggle'),
      onPressed: () => _toggleWalk(dogId),
      icon: Icon(on ? PhosphorIcons.check() : PhosphorIcons.plus()),
      label: Text(on ? 'On your walk · take off' : 'Add to walk'),
    );
  }

  /// Dogs shown on screen right now.
  int get _inView {
    final v = _viewport;
    if (v == null) return 0;
    final now = _drawnAt;
    return _pinList.where((p) {
      if (!p.isShownAt(now)) return false;
      final at = p.drawnAt;
      return at.lat >= v.south &&
          at.lat <= v.north &&
          at.lon >= v.west &&
          at.lon <= v.east;
    }).length;
  }

  @override
  Widget build(BuildContext context) {
    ref.onTabReset(ShellTab.map, _onTabReset);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Map'),
        actions: [
          // The same dogs as a list, nearest first.
          TextButton.icon(
            key: const Key('map-open-list'),
            onPressed: () => context.go('/near'),
            icon: const Icon(Icons.format_list_bulleted),
            label: const Text('List'),
          ),
        ],
      ),
      body: switch (_access) {
        null => const _MapSkeleton(),
        MapAccess.granted when _start == null => _finding(),
        // One tree with or without the strip: allowing location later keeps
        // the same map, which flies to the person.
        final MapAccess access => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Not above a walk: its card says where it starts, and a small
              // phone has no room for both.
              if (access != MapAccess.granted && _walkIds.isEmpty)
                _NoLocation(
                  access: access,
                  onRetry: () => _checkAccess(ask: true),
                ),
              Expanded(key: const ValueKey('map-area'), child: _map()),
            ],
          ),
      },
    );
  }

  /// Waiting for the first fix: the strip says so, above the map's place.
  Widget _finding() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CountStrip(
              state: _PinsState.finding,
              count: 0,
              nearYou: false,
              onRetry: _retry),
          const Expanded(child: _MapSkeleton()),
        ],
      );

  /// Whether everything on screen is near enough to you for the strip to say
  /// so: you have a fix, and no corner of the view is further than this.
  static const _nearMetres = 8000.0;

  bool get _viewIsNearYou {
    final v = _viewport;
    final me = _start;
    if (v == null || me == null || _noFix) return false;
    return [
      for (final lat in [v.south, v.north])
        for (final lon in [v.west, v.east]) (lat: lat, lon: lon),
    ].every((corner) => metresBetween(me, corner) <= _nearMetres);
  }

  /// A long walk scrolls in its card: the card's button stays on the screen, and
  /// under the strip and the card the map, [height] tall, has room for the walk.
  double _walkCardMax(double height) {
    final screen = MediaQuery.sizeOf(context).height;
    // A 4-inch phone with large text has no room for both: the card's own text
    // must stay in reach, and the map can be moved by hand.
    if (screen < 600) return screen / 2;
    // The strip, one line of small text at the normal size, at most twice as
    // large.
    final strip = MediaQuery.textScalerOf(context)
            .clamp(maxScaleFactor: 2)
            .scale(10) *
        3.8;
    return math.min(
        screen / 2, math.max(160, height - strip - kWalkRoom));
  }

  Widget _map() {
    if (_open case final open?) _watchOpenDog(open.id, open.name);
    final props = DogMapProps(
      start: _start!,
      startZoom: _noFix ? 4 : _startZoom,
      showMe: _access == MapAccess.granted,
      pins: _pinList,
      now: _drawnAt,
      onIdle: _onIdle,
      selected: _open?.id,
      onPinTap: _openSheet,
      walk: _walk,
      covered: () => _topKey.currentContext?.size?.height ?? 0,
      recentre: _recentre,
      onReady: () {
        if (mounted && !_mapReady) setState(() => _mapReady = true);
      },
    );
    return Stack(
      children: [
        Positioned.fill(
          child: Semantics(
            container: true,
            label: 'Map with dogs. The List button shows the dogs near you '
                'as a list.',
            child: widget.mapBuilder?.call(props) ??
                ref.read(dogMapBuilderProvider)(props),
          ),
        ),
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, area) => Stack(
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Column(
                    key: _topKey,
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _CountStrip(
                        state: _state,
                        count: _inView,
                        nearYou: _viewIsNearYou,
                        onRetry: _retry,
                      ),
                      if (_walkIds.isNotEmpty)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                              maxHeight: _walkCardMax(area.maxHeight)),
                          // Bigger than 200 %, the title and the button alone
                          // would fill it.
                          child: MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 2,
                            child: _WalkCard(
                              stops: _walk?.stops ?? _walkStops,
                              walk: _walk,
                              fromDog: _walkFromDog,
                              planning: _planning,
                              onPlan: _planWalk,
                              onClear: _clearWalk,
                              onOpenInMaps: _openInMaps,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Align(
            alignment: Alignment.bottomLeft,
            heightFactor: 1,
            child: MapAttribution(),
          ),
        ),
        if (!_mapReady)
          const Positioned.fill(
            child: IgnorePointer(child: _MapSkeleton()),
          ),
        if (_open case final open?)
          Positioned.fill(
            child: PopScope(
              // Back closes the sheet before it leaves the map.
              canPop: false,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) _closeSheet();
              },
              child: DogSheet(
                dogId: open.id,
                name: open.name,
                onClose: _closeSheet,
                action: _walkAction(open.id),
                bodyBuilder: widget.sheetBodyBuilder,
              ),
            ),
          ),
      ],
    );
  }
}

/// The dog walk, under the count strip: the dogs picked so far, then the
/// planned walk's length and time and the way to the maps app. Every stop is a
/// coarse cell, and the card says so.
class _WalkCard extends StatelessWidget {
  const _WalkCard({
    required this.stops,
    required this.walk,
    required this.fromDog,
    required this.planning,
    required this.onPlan,
    required this.onClear,
    required this.onOpenInMaps,
  });

  final List<WalkStop> stops;
  final DogWalk? walk;
  final bool fromDog;
  final bool planning;
  final VoidCallback onPlan;
  final VoidCallback onClear;
  final VoidCallback onOpenInMaps;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final walk = this.walk;
    final n = stops.length;
    return DecoratedBox(
      key: const Key('walk-card'),
      decoration: BoxDecoration(
        color: t.paper,
        border: Border(bottom: BorderSide(color: t.rule)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(PhosphorIcons.mapTrifold(), size: 18, color: t.ink),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    (n == 1 ? 'Dog walk · 1 dog' : 'Dog walk · $n dogs')
                        .toUpperCase(),
                    style: theme.textTheme.labelSmall?.copyWith(color: t.ink),
                  ),
                ),
                TextButton(onPressed: onClear, child: const Text('Clear')),
              ],
            ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (var i = 0; i < n; i++)
                          _StopChip(
                            number: walk == null ? null : i + 1,
                            name: stops[i].name,
                          ),
                      ],
                    ),
                    if (walk != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        '${walkDistanceLabel(walk.walkMetres)} · '
                        '${walkTimeLabel(walk.minutes)} on foot',
                        key: const Key('walk-summary'),
                        style:
                            theme.textTheme.titleSmall?.copyWith(color: t.ink),
                      ),
                      Text(
                        '${fromDog ? 'From ${walk.stops.first.name}, as we '
                                'couldn’t find you. ' : 'From where you are. '}'
                        'Each stop is where the dog’s person put its pin. The '
                        'dog is usually somewhere in the 100 m circle around '
                        'it: look around when you get there.',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: t.inkMuted),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            if (walk == null)
              FilledButton.icon(
                onPressed: planning ? null : onPlan,
                icon: planning
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(PhosphorIcons.mapTrifold()),
                label: Text(n == 1 ? 'Walk to this dog' : 'Plan the walk'),
              )
            else
              FilledButton.icon(
                onPressed: onOpenInMaps,
                icon: Icon(_appleMaps
                    ? PhosphorIcons.appleLogo()
                    : PhosphorIcons.mapTrifold()),
                label: Text('Open in $_mapsApp'),
              ),
          ],
        ),
      ),
    );
  }
}

/// A dog on the walk card: its stop number once planned, and its name.
class _StopChip extends StatelessWidget {
  const _StopChip({required this.number, required this.name});

  final int? number;
  final String name;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final style = Theme.of(context).textTheme.bodySmall;
    final dot = math.max(18.0, MediaQuery.textScalerOf(context).scale(18));
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 2, 8, 2),
      decoration: BoxDecoration(
        color: t.raised,
        border: Border.all(color: t.rule),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (number case final number?)
            Container(
              width: dot,
              height: dot,
              alignment: Alignment.center,
              margin: const EdgeInsets.only(right: 4),
              decoration: BoxDecoration(
                color: t.highlighter,
                shape: BoxShape.circle,
                border: Border.all(color: t.ink),
              ),
              child: Text(
                '$number',
                style: style?.copyWith(
                    color: t.onHighlighter, fontWeight: FontWeight.bold),
              ),
            )
          else
            const SizedBox(width: 4),
          Flexible(child: Text(name, style: style?.copyWith(color: t.ink))),
        ],
      ),
    );
  }
}

class _MapSkeleton extends StatelessWidget {
  const _MapSkeleton();

  @override
  Widget build(BuildContext context) => const SizedBox.expand(
        child: SkeletonBlock(height: double.infinity, radius: 0),
      );
}

/// The line across the top of the map: how many dogs are on screen, or why
/// there are none.
class _CountStrip extends StatelessWidget {
  const _CountStrip({
    required this.state,
    required this.count,
    required this.nearYou,
    required this.onRetry,
  });

  final _PinsState state;
  final int count;

  /// The count is of dogs near you, not of wherever the map was moved to.
  final bool nearYou;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final label = theme.textTheme.labelSmall?.copyWith(color: t.ink);
    final where = nearYou ? 'near you' : 'in this area';
    final (text, hint) = switch (state) {
      _PinsState.finding => ('Finding you…', null),
      _PinsState.idle || _PinsState.loading => ('Looking for dogs…', null),
      _PinsState.tooWide => ('Zoom in to see dogs', null),
      _PinsState.failed => ('Couldn’t load dogs. Are you offline?', null),
      _PinsState.ready when count == 0 => (
          'No dogs here yet',
          'Register a street dog and it shows up here.',
        ),
      _PinsState.ready => (
          count == 1 ? '1 dog $where' : '$count dogs $where',
          null,
        ),
    };
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.raised,
          border: Border(bottom: BorderSide(color: t.rule)),
        ),
        // Bigger than 200 %, it would cover a small phone's map.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 2,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Icon(
                  state == _PinsState.failed
                      ? PhosphorIcons.wifiSlash()
                      : PhosphorIcons.dog(),
                  size: 18,
                  color: t.ink,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(text.toUpperCase(), style: label),
                      if (hint != null)
                        Text(
                          hint,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: t.inkMuted),
                        ),
                    ],
                  ),
                ),
                if (state == _PinsState.failed)
                  TextButton(onPressed: onRetry, child: const Text('Try again')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Above the map when it can't see where you are: why, and the way to fix it.
class _NoLocation extends StatefulWidget {
  const _NoLocation({required this.access, required this.onRetry});

  final MapAccess access;
  final VoidCallback onRetry;

  @override
  State<_NoLocation> createState() => _NoLocationState();
}

class _NoLocationState extends State<_NoLocation> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final MapAccess access = widget.access;
    final serviceOff = access == MapAccess.serviceOff;
    return Material(
      key: const Key('map-no-location'),
      color: theme.colorScheme.surfaceContainerHighest,
      // With large text it scrolls: the map under it, and the dog's page that
      // opens over the map, need the rest of the screen.
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.3),
        // The bar is drawn only when there is more than fits.
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('We can’t see where you are',
                    style: theme.textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  serviceOff
                      ? 'Location is off on this phone. Turn it on to see dogs near '
                          'you. Your location stays on your phone.'
                      : 'Turn on location for Snoutbook in Settings to see dogs '
                          'near you. Your location stays on your phone.',
                  style: theme.textTheme.bodySmall,
                ),
                Wrap(
                  alignment: WrapAlignment.end,
                  children: [
                    if (access == MapAccess.denied)
                      TextButton(onPressed: widget.onRetry, child: const Text('Try again')),
                    TextButton.icon(
                      onPressed: () => AppSettings.openAppSettings(
                        type: serviceOff
                            ? AppSettingsType.location
                            : AppSettingsType.settings,
                      ),
                      icon: Icon(PhosphorIcons.gear()),
                      label: const Text('Open Settings'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
