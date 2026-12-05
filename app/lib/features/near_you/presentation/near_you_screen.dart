import 'dart:convert';

import 'package:app_settings/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/decode_width.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';
import '../../board/application/area_dogs.dart';
import '../../map/application/dog_walk.dart' show WalkPoint;
import '../../map/application/my_position.dart';
import '../../map/data/map_location.dart';
import '../../notifications/application/push_service.dart';
import '../../notifications/presentation/push_settings.dart';
import '../../scan/application/pick_ranking.dart' show metresToGeohash;
import '../../shell/presentation/main_shell.dart' show openAddDog;

/// One dog on the list: its pin, and how far its pin is from the phone.
typedef NearDog = ({MapPin pin, double metres});

/// The dogs pinned around [here], nearest first. Null when the pins couldn't
/// be read.
final nearDogsProvider =
    FutureProvider.autoDispose.family<List<NearDog>?, WalkPoint>((ref, here) async {
  final pins = await pinsAround(ref.read(mapPinRepositoryProvider), here);
  if (pins == null) return null;
  return [for (final p in pins) (pin: p, metres: metresToGeohash(p.cell, here))];
});

/// "about 300 m", "about 1.2 km", "about 12 km". Pins are cells, not points.
String distanceLabel(double metres) {
  if (metres < 1000) {
    final m = (metres / 100).round().clamp(1, 9) * 100;
    return 'about $m m';
  }
  final km = metres / 1000;
  return km < 10 ? 'about ${km.toStringAsFixed(1)} km' : 'about ${km.round()} km';
}

/// "seen today", "seen yesterday", "seen 3 days ago", "seen 2 weeks ago",
/// "seen 4 months ago".
String seenLabel(DateTime seenAt, DateTime now) {
  final days = now.difference(seenAt).inDays;
  if (days <= 0) return 'seen today';
  if (days == 1) return 'seen yesterday';
  if (days < 14) return 'seen $days days ago';
  if (days < 60) return 'seen ${days ~/ 7} weeks ago';
  return 'seen ${days ~/ 30} months ago';
}

/// Opens the phone's settings page for location; tests watch it instead.
final openLocationSettingsProvider =
    Provider<Future<void> Function(MapAccess)>((ref) => (access) =>
        AppSettings.openAppSettings(
          type: access == MapAccess.serviceOff
              ? AppSettingsType.location
              : AppSettingsType.settings,
        ));

/// DOGS NEAR YOU (round 7): the list behind the map's List button. The dogs of
/// the phone's ~4.9 km cell and the eight around it, nearest first; a tap
/// opens the dog. The map is one tap away.
class NearYouScreen extends ConsumerWidget {
  const NearYouScreen({super.key, this.now});

  /// For tests.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(myPositionProvider);
    // A fresh position may be a new cell: its topics follow.
    ref.listen(myPositionProvider, (_, next) {
      if (next.hasValue) ref.invalidate(pushSyncProvider);
    });
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dogs near you'),
        actions: [
          TextButton.icon(
            key: const Key('near-open-map'),
            onPressed: () => context.go('/map'),
            icon: Icon(PhosphorIcons.mapTrifold()),
            label: const Text('Map'),
          ),
        ],
      ),
      body: Column(
        children: [
          const PushOptInCard(),
          Expanded(
            child: position.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => _noLocation(ref),
              data: (here) => here == null
                  ? _noLocation(ref)
                  : _List(here: here, now: (now ?? DateTime.now)()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _noLocation(WidgetRef ref) => _NoLocation(
        onAllow: () => _allow(ref),
        onResume: () => ref.invalidate(myPositionProvider),
      );

  Future<void> _allow(WidgetRef ref) async {
    final access = await ref.read(mapLocationProvider).access(ask: true);
    // The phone won't ask again: only its settings can turn this on.
    if (access == MapAccess.deniedForever || access == MapAccess.serviceOff) {
      await ref.read(openLocationSettingsProvider)(access);
      return;
    }
    ref.invalidate(myPositionProvider);
  }
}

class _List extends ConsumerWidget {
  const _List({required this.here, required this.now});

  final WalkPoint here;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final dogs = ref.watch(nearDogsProvider(here));
    Future<void> refresh() async {
      ref.invalidate(myPositionProvider);
      // Awaited, so the spinner stays until the list is in.
      ref.invalidate(nearDogsProvider(here));
      try {
        await ref.read(nearDogsProvider(here).future);
      } catch (_) {
        // The list itself shows the error.
      }
    }

    return RefreshIndicator(
      onRefresh: refresh,
      child: dogs.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const _Message(
          text: 'We couldn’t load the dogs around you. Pull down to try again.',
        ),
        data: (list) {
          if (list == null) {
            return const _Message(
              text: 'We couldn’t load the dogs around you. Pull down to try '
                  'again.',
            );
          }
          if (list.isEmpty) return const _Empty();
          return ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
            itemCount: list.length,
            separatorBuilder: (_, _) => Divider(height: 1, color: t.rule),
            itemBuilder: (context, i) {
              final (:pin, :metres) = list[i];
              return ListTile(
                key: Key('near-${pin.dogId}'),
                minVerticalPadding: AppSpace.s,
                leading: _Thumb(pin: pin),
                title: Text(pin.name, style: text.titleMedium),
                subtitle: Text(
                  '${distanceLabel(metres)} · ${seenLabel(pin.seenAt, now)}',
                  style: text.bodyMedium?.copyWith(color: t.inkMuted),
                ),
                trailing: Icon(PhosphorIcons.caretRight(), color: t.inkMuted),
                onTap: () => context.push('/dog/${pin.dogId}'),
              );
            },
          );
        },
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.pin});

  final MapPin pin;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    const size = 56.0;
    final encoded = pin.thumb;
    if (encoded != null) {
      try {
        return ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Image.memory(base64Decode(encoded),
              width: size,
              height: size,
              cacheWidth: decodeWidth(context, size),
              fit: BoxFit.cover,
              gaplessPlayback: true),
        );
      } on FormatException {
        // Falls through to the placeholder.
      }
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: t.raised,
        border: Border.all(color: t.rule),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Icon(PhosphorIcons.dog(), color: t.inkMuted),
    );
  }
}

/// Text that can still be pulled down to refresh.
class _Message extends StatelessWidget {
  const _Message({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(AppSpace.l),
        children: [Text(text, style: Theme.of(context).textTheme.bodyLarge)],
      );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(AppSpace.l),
        children: [
          Text('No dogs on the map around you yet.',
              style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: AppSpace.m),
          FilledButton.icon(
            key: const Key('near-register'),
            onPressed: () => openAddDog(context),
            icon: Icon(PhosphorIcons.plusCircle()),
            label: const Text('Register a dog'),
          ),
        ],
      );
}

class _NoLocation extends StatefulWidget {
  const _NoLocation({required this.onAllow, required this.onResume});

  final VoidCallback onAllow;

  /// Back from the phone's settings: look again.
  final VoidCallback onResume;

  @override
  State<_NoLocation> createState() => _NoLocationState();
}

class _NoLocationState extends State<_NoLocation> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => widget.onResume());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(AppSpace.l),
        children: [
          Text('Snoutbook shows the dogs that live around you. Allow '
              'location to see them.',
              style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: AppSpace.m),
          FilledButton.icon(
            key: const Key('near-allow-location'),
            onPressed: widget.onAllow,
            icon: Icon(PhosphorIcons.mapPin()),
            label: const Text('Allow location'),
          ),
          const SizedBox(height: AppSpace.s),
          OutlinedButton(
            onPressed: () => openAddDog(context),
            child: const Text('Register a dog'),
          ),
        ],
      );
}
