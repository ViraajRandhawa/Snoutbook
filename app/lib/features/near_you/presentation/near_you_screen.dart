import 'dart:convert';

import 'package:app_settings/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/busy.dart';
import '../../../core/widgets/decode_width.dart';
import '../../../core/widgets/large_title_scaffold.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';
import '../../board/application/area_dogs.dart';
import '../../map/application/dog_walk.dart' show WalkPoint;
import '../../map/application/my_position.dart';
import '../../map/application/walk_picks.dart';
import '../../map/data/map_location.dart';
import '../../map/data/pin_cache.dart';
import '../../notifications/application/push_service.dart';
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
  // By the calendar: last night is yesterday, however few hours ago.
  final a = seenAt.toLocal(), b = now.toLocal();
  final days = DateTime.utc(b.year, b.month, b.day)
      .difference(DateTime.utc(a.year, a.month, a.day))
      .inDays;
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
    final here = position.value;
    Future<void> refresh() async {
      ref.invalidate(myPositionProvider);
      if (here == null) return;
      // Awaited, so the spinner stays until the list is in.
      ref.invalidate(nearDogsProvider(here));
      try {
        await ref.read(nearDogsProvider(here).future);
      } catch (_) {
        // The list itself shows the error.
      }
    }

    // The large title (spec G6); the map is one tap away at the trailing edge.
    return LargeTitleScaffold(
      title: 'Dogs near you',
      trailing: TextButton.icon(
        key: const Key('near-open-map'),
        onPressed: () => context.go('/map'),
        icon: Icon(PhosphorIcons.mapTrifold()),
        label: const Text('Map'),
      ),
      onRefresh: refresh,
      slivers: [
        ...position.when(
          loading: () => const [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Loading(child: Center(child: CircularProgressIndicator())),
            ),
          ],
          error: (_, _) => [_noLocation(context, ref)],
          data: (here) => here == null
              ? [_noLocation(context, ref)]
              : _list(context, ref, here, (now ?? DateTime.now)()),
        ),
      ],
    );
  }

  List<Widget> _list(
      BuildContext context, WidgetRef ref, WalkPoint here, DateTime now) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    const couldNot =
        'We couldn’t load the dogs around you. Pull down to try again.';
    final picks = ref.watch(walkPicksProvider);
    return ref.watch(nearDogsProvider(here)).when(
          loading: () => const [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Loading(child: Center(child: CircularProgressIndicator())),
            ),
          ],
          error: (_, _) => const [_Message(text: couldNot)],
          data: (list) {
            if (list == null) return const [_Message(text: couldNot)];
            if (list.isEmpty) return const [_Empty()];
            return [
              SliverPadding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
                sliver: SliverList.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, indent: 88, color: t.rule),
                  itemBuilder: (context, i) {
                    final (:pin, :metres) = list[i];
                    final row = ListTile(
                      key: Key('near-${pin.dogId}'),
                      minVerticalPadding: AppSpace.s,
                      leading: _Thumb(pin: pin),
                      title: Text(pin.name, style: text.titleMedium),
                      subtitle: Text(
                        '${distanceLabel(metres)} · '
                        '${seenLabel(pin.seenAt, now)}',
                        style: text.bodyMedium?.copyWith(color: t.inkMuted),
                      ),
                      trailing:
                          Icon(PhosphorIcons.caretRight(), color: t.inkMuted),
                      onTap: () => context.push('/dog/${pin.dogId}'),
                    );
                    // Pets are no walk stops, as on the map.
                    if (pin.kind == DogKind.pet) return row;
                    final on = picks.contains(pin.dogId);
                    // On the map a dog goes on the walk by its pin, which
                    // can't be found by ear.
                    return MergeSemantics(
                      child: Semantics(
                        customSemanticsActions: {
                          CustomSemanticsAction(
                                  label: on
                                      ? 'Take off your walk'
                                      : 'Add to walk'):
                              () => _toggleWalk(context, ref, here, pin),
                        },
                        child: row,
                      ),
                    );
                  },
                ),
              ),
            ];
          },
        );
  }

  void _toggleWalk(
      BuildContext context, WidgetRef ref, WalkPoint here, MapPin pin) {
    void say(String text) => ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));

    final picks = ref.read(walkPicksProvider.notifier);
    if (ref.read(walkPicksProvider).contains(pin.dogId)) {
      picks.toggle(pin.dogId);
      say('${pin.name} is off your walk.');
    } else if (!ref.read(pinCacheProvider).keep(pin)) {
      // Archived or switched off since this list was read.
      ref.invalidate(nearDogsProvider(here));
      say('${pin.name} isn’t on the map any more.');
    } else if (!picks.toggle(pin.dogId)) {
      say(kWalkFull);
    } else {
      say('${pin.name} is on your walk. Open the map to plan it.');
    }
  }

  Widget _noLocation(BuildContext context, WidgetRef ref) {
    // Looks again and waits for the answer, so the button shows it.
    Future<void> look() async {
      ref.invalidate(myPositionProvider);
      // Kept until it answers: leaving the page would end the search with an
      // error, told on the next page.
      final app = ProviderScope.containerOf(context, listen: false);
      final kept = app.listen(myPositionProvider, (_, _) {});
      try {
        await app.read(myPositionProvider.future);
      } finally {
        kept.close();
      }
    }

    return switch (ref.watch(myLocationAccessProvider).value) {
      null => const SliverToBoxAdapter(), // a moment, no more
      MapAccess.granted => _NoLocation(
          text: 'We couldn’t find where you are. Try again, outdoors if you '
              'can.',
          button: 'Try again',
          buttonKey: const Key('near-try-again'),
          onPressed: look,
          onResume: () => ref.invalidate(myPositionProvider),
        ),
      _ => _NoLocation(
          text: 'Snoutbook shows the dogs that live around you. Allow '
              'location to see them.',
          button: 'Allow location',
          buttonKey: const Key('near-allow-location'),
          onPressed: () => _allow(context, ref, look),
          onResume: () => ref.invalidate(myPositionProvider),
        ),
    };
  }

  Future<void> _allow(BuildContext context, WidgetRef ref,
      Future<void> Function() look) async {
    final access = await ref.read(mapLocationProvider).access(ask: true);
    if (!context.mounted) return;
    // The phone won't ask again: only its settings can turn this on.
    if (access == MapAccess.deniedForever || access == MapAccess.serviceOff) {
      await ref.read(openLocationSettingsProvider)(access);
      return;
    }
    await look();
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

/// A line of text under the title; the page can still be pulled to refresh.
class _Message extends StatelessWidget {
  const _Message({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => SliverPadding(
        padding: const EdgeInsets.all(AppSpace.l),
        sliver: SliverToBoxAdapter(
          child: Announced(Text(text, style: Theme.of(context).textTheme.bodyLarge)),
        ),
      );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => SliverPadding(
        padding: const EdgeInsets.all(AppSpace.l),
        sliver: SliverList.list(children: [
          Text('No dogs on the map around you yet.',
              style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: AppSpace.m),
          FilledButton.icon(
            key: const Key('near-register'),
            onPressed: () => openAddDog(context),
            icon: Icon(PhosphorIcons.plusCircle()),
            label: const Text('Register a dog'),
          ),
        ]),
      );
}

class _NoLocation extends StatefulWidget {
  const _NoLocation({
    required this.text,
    required this.button,
    required this.buttonKey,
    required this.onPressed,
    required this.onResume,
  });

  final String text;
  final String button;
  final Key buttonKey;
  final Future<void> Function() onPressed;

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
  Widget build(BuildContext context) => SliverPadding(
        padding: const EdgeInsets.all(AppSpace.l),
        sliver: SliverList.list(children: [
          Text(widget.text, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: AppSpace.m),
          AsyncButton.filled(
            key: widget.buttonKey,
            onPressed: widget.onPressed,
            icon: Icon(PhosphorIcons.mapPin()),
            child: Text(widget.button),
          ),
          const SizedBox(height: AppSpace.s),
          OutlinedButton(
            onPressed: () => openAddDog(context),
            child: const Text('Register a dog'),
          ),
        ]),
      );
}
