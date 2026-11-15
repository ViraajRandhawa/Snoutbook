import 'dart:async';

import 'package:app_settings/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/location/geohash.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/notebook/notebook_message.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';
import '../data/map_location.dart';
import 'dog_map_view.dart';
import 'map_style.dart';

/// The dog map ([ADR-0023]): the dogs around you, street dogs by their street,
/// pets by their area if their owner chose to show it.
///
/// Location is asked for the first time this screen opens, not at launch.
/// Your position only centres the map and draws your dot; it stays on the
/// phone.
class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({this.mapBuilder, this.clock, super.key});

  /// Stands in for the MapLibre view in tests.
  final Widget Function(DogMapProps props)? mapBuilder;

  final DateTime Function()? clock;

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

enum _PinsState { idle, loading, tooWide, failed, ready }

class _MapScreenState extends ConsumerState<MapScreen>
    with WidgetsBindingObserver {
  /// Pins are loaded by geohash-5 cell (~4.9 km), at most this many at once.
  /// Wider than that, the map asks you to zoom in instead of loading a city.
  static const _maxCells = 6;
  static const _minZoom = 12.0;
  static const _startZoom = 15.0;

  /// Loaded cells are reused for this long before they are asked for again.
  static const _fresh = Duration(minutes: 2);

  /// Where the map opens with no fix: all of India, zoomed out.
  static const _india = (lat: 22.5, lon: 79.0);

  MapAccess? _access;
  ({double lat, double lon})? _start;
  bool _noFix = false;
  bool _mapReady = false;

  final _pins = <String, MapPin>{};
  List<MapPin> _pinList = const [];

  /// The time the pins on the map were judged against (fresh or faded). Set
  /// when they load, so a rebuild doesn't redraw them.
  DateTime _drawnAt = DateTime(0);
  final _loadedAt = <String, DateTime>{};
  MapViewport? _viewport;
  _PinsState _state = _PinsState.idle;
  int _load = 0;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_checkAccess(ask: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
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
    setState(() => _access = access);
    if (access == MapAccess.granted && _start == null) {
      final at = await location.roughPosition();
      if (!mounted) return;
      setState(() {
        _start = at ?? _india;
        _noFix = at == null;
      });
    }
  }

  Future<void> _onIdle(MapViewport v) async {
    if (!mounted) return;
    _viewport = v;
    final cells = v.zoom < _minZoom
        ? null
        : geohashesCovering(
            south: v.south,
            west: v.west,
            north: v.north,
            east: v.east,
            precision: kGeohashPrecision,
            max: _maxCells,
          );
    if (cells == null) {
      setState(() => _state = _PinsState.tooWide);
      return;
    }
    final now = _now();
    final stale = [
      for (final c in cells)
        if (now.difference(_loadedAt[c] ?? DateTime(0)) > _fresh) c,
    ];
    if (stale.isEmpty) {
      setState(() => _state = _PinsState.ready);
      return;
    }
    final load = ++_load;
    setState(() => _state = _PinsState.loading);
    final repo = ref.read(mapPinRepositoryProvider);
    try {
      final results = await Future.wait(stale.map(repo.pinsIn));
      if (!mounted) return;
      for (var i = 0; i < stale.length; i++) {
        _pins.removeWhere((_, p) => p.cell.startsWith(stale[i]));
        for (final p in results[i]) {
          _pins[p.dogId] = p;
        }
        _loadedAt[stale[i]] = now;
      }
      if (load != _load) return;
      setState(() {
        _pinList = List.unmodifiable(_pins.values);
        _drawnAt = now;
        _state = _PinsState.ready;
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
    _loadedAt.clear();
    unawaited(_onIdle(v));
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
    return Scaffold(
      appBar: AppBar(title: const Text('Map')),
      body: switch (_access) {
        null => const _MapSkeleton(),
        MapAccess.granted => _start == null ? const _MapSkeleton() : _map(),
        final MapAccess access => _NoLocation(
            access: access,
            onRetry: () => _checkAccess(ask: true),
          ),
      },
    );
  }

  Widget _map() {
    final props = DogMapProps(
      start: _start!,
      startZoom: _noFix ? 4 : _startZoom,
      pins: _pinList,
      now: _drawnAt,
      onIdle: _onIdle,
      onPinTap: (dogId) => context.push('/dog/$dogId'),
      onReady: () {
        if (mounted && !_mapReady) setState(() => _mapReady = true);
      },
    );
    return Stack(
      children: [
        Positioned.fill(
          child: widget.mapBuilder?.call(props) ?? DogMapView(props),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _CountStrip(
            state: _state,
            count: _inView,
            onRetry: _retry,
          ),
        ),
        const Positioned(left: 0, bottom: 0, child: _Attribution()),
        if (!_mapReady)
          const Positioned.fill(
            child: IgnorePointer(child: _MapSkeleton()),
          ),
      ],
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
    required this.onRetry,
  });

  final _PinsState state;
  final int count;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final label = theme.textTheme.labelSmall?.copyWith(color: t.ink);
    final (text, hint) = switch (state) {
      _PinsState.idle || _PinsState.loading => ('Looking for dogs…', null),
      _PinsState.tooWide => ('Zoom in to see dogs', null),
      _PinsState.failed => ('Sorry, we couldn’t load the dogs here', null),
      _PinsState.ready when count == 0 => (
          'No dogs here yet',
          'Register a street dog and it shows up here.',
        ),
      _PinsState.ready => (
          count == 1 ? '1 dog near you' : '$count dogs near you',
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
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(PhosphorIcons.dog(), size: 18, color: t.ink),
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
    );
  }
}

/// OpenStreetMap's licence asks for this wherever the map is shown.
class _Attribution extends StatelessWidget {
  const _Attribution();

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return ColoredBox(
      color: t.paper.withValues(alpha: 0.85),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          kMapAttribution,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: t.inkMuted, fontSize: 10),
        ),
      ),
    );
  }
}

/// Location is off or refused. Settings is one tap away, and the map says
/// plainly that your location stays on your phone.
class _NoLocation extends StatelessWidget {
  const _NoLocation({required this.access, required this.onRetry});

  final MapAccess access;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final serviceOff = access == MapAccess.serviceOff;
    return NotebookMessage(
      title: 'We can’t see where you are',
      subtitle: serviceOff
          ? 'Location is off on this phone. Turn it on to see dogs near you. '
              'Your location stays on your phone.'
          : 'Turn on location for Snoutbook in Settings to see dogs near you. '
              'Your location stays on your phone.',
      action: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          OutlinedButton.icon(
            onPressed: () => AppSettings.openAppSettings(
              type: serviceOff
                  ? AppSettingsType.location
                  : AppSettingsType.settings,
            ),
            icon: Icon(PhosphorIcons.gear()),
            label: const Text('Open Settings'),
          ),
          if (access == MapAccess.denied) ...[
            const SizedBox(height: 10),
            TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ],
      ),
    );
  }
}
