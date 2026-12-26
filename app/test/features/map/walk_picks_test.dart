import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/map/application/dog_walk.dart';
import 'package:pawid/features/map/application/walk_picks.dart';
import 'package:pawid/features/map/data/pin_cache.dart';

class _Who extends Notifier<AppUser?> {
  @override
  AppUser? build() => null;

  void set(String? uid) =>
      state = uid == null ? null : AppUser(uid: uid, displayName: uid);
}

final _who = NotifierProvider<_Who, AppUser?>(_Who.new);

final _seen = DateTime.utc(2026, 11, 16, 12);

MapPin _pin(String id) => MapPin(
      dogId: id,
      cell: 'tdr1vab',
      kind: DogKind.street,
      name: id,
      seenAt: _seen,
    );

void main() {
  late ProviderContainer app;

  setUp(() {
    app = ProviderContainer(overrides: [
      currentUserProvider.overrideWith((ref) => ref.watch(_who)),
    ]);
    addTearDown(app.dispose);
  });

  List<String> picks() => app.read(walkPicksProvider);
  bool toggle(String id) => app.read(walkPicksProvider.notifier).toggle(id);
  void onMap(List<String> ids) => app
      .read(pinCacheProvider)
      .put('tdr1v', [for (final id in ids) _pin(id)], _seen);

  test('a dog that leaves the map makes room, with no map open', () {
    final ids = [for (var i = 0; i < kMaxWalkStops; i++) 'dog$i'];
    onMap([...ids, 'kali', 'moti']);
    for (final id in ids) {
      expect(toggle(id), isTrue);
    }
    expect(toggle('kali'), isFalse, reason: 'full');

    app.read(pinCacheProvider).forget('dog0');
    expect(picks(), isNot(contains('dog0')));
    expect(toggle('kali'), isTrue);

    app.read(pinCacheProvider).changed('dog1', off: true);
    expect(picks(), isNot(contains('dog1')));
    expect(toggle('moti'), isTrue);
  });

  test('an edited dog stays on the walk', () {
    onMap(['kali']);
    toggle('kali');
    app.read(pinCacheProvider).changed('kali');
    expect(picks(), ['kali']);
  });

  test('signing in keeps the walk, signing out ends it', () {
    onMap(['kali']);
    toggle('kali');
    app.read(_who.notifier).set('asha');
    expect(picks(), ['kali']);
    app.read(_who.notifier).set(null);
    expect(picks(), isEmpty);
  });

  test('the next person starts with no walk, also when nothing looked between',
      () {
    onMap(['kali']);
    app.read(_who.notifier).set('asha');
    toggle('kali');
    app.read(_who.notifier).set(null);
    app.read(_who.notifier).set('ravi');
    expect(picks(), isEmpty);
  });
}
