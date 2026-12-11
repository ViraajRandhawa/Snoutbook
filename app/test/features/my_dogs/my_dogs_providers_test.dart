import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/my_dogs/application/my_dogs_providers.dart';

/// The app-wide list is full of other people's dogs; the owner's own query
/// still has theirs.
class _Repo implements DogRepository {
  final asked = <String>[];

  @override
  Stream<List<Dog>> watchDogs() => Stream.value([
        for (var i = 0; i < 200; i++)
          Dog.fromMap('x$i', {'name': 'X$i', 'registeredBy': 'someone'}),
      ]);

  @override
  Stream<List<Dog>> watchMyDogs(String uid) {
    asked.add(uid);
    return Stream.value(
        [Dog.fromMap('old', {'name': 'Bruno', 'registeredBy': uid})]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

void main() {
  test('My Dogs is its own query: an older dog stays past 200 others (H13)',
      () async {
    final repo = _Repo();
    final container = ProviderContainer(overrides: [
      currentUserProvider
          .overrideWithValue(const AppUser(uid: 'me', displayName: 'Me')),
      dogRepositoryProvider.overrideWithValue(repo),
    ]);
    addTearDown(container.dispose);

    final sub = container.listen(myDogsProvider, (_, _) {});
    addTearDown(sub.close);
    await pumpEventQueue();
    expect(container.read(myDogsProvider).value?.map((d) => d.id), ['old']);
    expect(repo.asked, ['me']);
  });

  test('signed out: no dogs and no query', () async {
    final repo = _Repo();
    final container = ProviderContainer(overrides: [
      currentUserProvider.overrideWithValue(null),
      dogRepositoryProvider.overrideWithValue(repo),
    ]);
    addTearDown(container.dispose);

    final sub = container.listen(myDogsProvider, (_, _) {});
    addTearDown(sub.close);
    await pumpEventQueue();
    expect(container.read(myDogsProvider).value, isEmpty);
    expect(repo.asked, isEmpty);
  });
}
