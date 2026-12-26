import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../data/pin_cache.dart';
import 'dog_walk.dart';

/// The dogs picked for a walk, in the order they were added. The map and the
/// list of dogs near you both add to it, and each takes the other's place on
/// the screen, so it is kept here. Only while the app runs, and only for the
/// person who picked them: signing out ends the walk, signing in keeps it. A
/// dog that leaves the map, or becomes a pet, leaves the walk, whichever page
/// is open.
class WalkPicks extends Notifier<List<String>> {
  String? _uid;

  @override
  List<String> build() {
    final cache = ref.watch(pinCacheProvider);
    void check() => keepWhere(cache.isStop);
    cache.addListener(check);
    ref.onDispose(() => cache.removeListener(check));

    final before = _uid;
    _uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    final picks = stateOrNull ?? const <String>[];
    return before == null || before == _uid ? picks : const [];
  }

  /// Adds [dogId], or takes it off when it is on. False when the walk is full.
  bool toggle(String dogId) {
    if (state.contains(dogId)) {
      state = [
        for (final id in state)
          if (id != dogId) id,
      ];
      return true;
    }
    if (state.length >= kMaxWalkStops) return false;
    state = [...state, dogId];
    return true;
  }

  /// Takes off the dogs that are no stop any more.
  void keepWhere(bool Function(String dogId) isStop) {
    final kept = state.where(isStop).toList();
    if (kept.length != state.length) state = kept;
  }

  void clear() => state = const [];
}

final walkPicksProvider =
    NotifierProvider<WalkPicks, List<String>>(WalkPicks.new);

/// Said when [WalkPicks.toggle] refuses.
const kWalkFull =
    'A walk takes up to $kMaxWalkStops dogs. Take one off to add another.';
