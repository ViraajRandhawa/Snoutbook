import 'dart:async';

import 'package:app_settings/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/notebook/notebook_message.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';
import '../data/map_location.dart';
import '../data/pin_cache.dart';
import 'dog_map_view.dart';
import 'dog_sheet.dart';
import 'map_attribution.dart';

/// The dog map ([ADR-0023]): the dogs around you, street dogs by their street,
/// pets by their area if their owner chose to show it.
///
/// Location is asked for the first time this screen opens, not at launch.
/// Your position only centres the map and draws your dot; it stays on the
/// phone.
class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({
    this.mapBuilder,
    this.clock,
    @visibleForTesting this.sheetBodyBuilder,
    super.key,
  });

  /// Stands in for the MapLibre view in tests.
  final Widget Function(DogMapProps props)? mapBuilder;

  final DateTime Function()? clock;

  /// Tests swap the profile in the sheet (it reads Firestore) for a stand-in.
  final Widget Function(String dogId, ScrollController controller)?
      sheetBodyBuilder;

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

enum _PinsState { idle, loading, tooWide, failed, ready }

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
  /// budget: see [PinCache]).
  final _cache = PinCache();
  List<MapPin> _pinList = const [];

  /// The time the pins on the map were judged against (fresh or faded). Set
  /// when they load, so a rebuild doesn't redraw them.
  DateTime _drawnAt = DateTime(0);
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
    final load = ++_load;
    setState(() => _state = _PinsState.loading);
    final repo = ref.read(mapPinRepositoryProvider);
    try {
      final results = await Future.wait(stale.map(repo.pinsIn));
      if (!mounted) return;
      for (var i = 0; i < stale.length; i++) {
        _cache.put(stale[i], results[i], now);
      }
      if (load != _load) return;
      setState(() {
        _pinList = List.unmodifiable(_cache.pins);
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
      selected: _open?.id,
      onPinTap: _openSheet,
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
        const Positioned(left: 0, bottom: 0, child: MapAttribution()),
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
                bodyBuilder: widget.sheetBodyBuilder,
              ),
            ),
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
