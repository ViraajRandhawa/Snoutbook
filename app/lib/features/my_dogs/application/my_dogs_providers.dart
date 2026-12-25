import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/told.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../auth/application/auth_controller.dart';

/// Dogs **this user registered**: the list scope-v1 sanctions
/// ("Minimal lists: My Dogs (registered by me)"); ADR-0018 removed the
/// browse-all directory.
///
/// Its own query on the owner (H13, Duet test pass 2026-12-11): filtering
/// the app-wide [dogsProvider] (the newest 200 dogs) lost a person's older
/// dogs once the app had more than 200.
///
/// This is a **UI scoping change, not an access control**: dogs remain
/// public-read by ADR-0012.
final myDogsProvider = Provider<AsyncValue<List<Dog>>>((ref) {
  final uid = ref.watch(currentUserProvider)?.uid;
  final read = ref.watch(_ownDogsProvider);
  // What is held may still be the account before's, or nobody's empty list.
  if (read.value case final held? when held.uid == uid) {
    return AsyncData(held.dogs);
  }
  return read.hasError
      ? AsyncError(read.error!, read.stackTrace!)
      : const AsyncLoading();
});

/// For Try again on My dogs: done once they have been read once more.
Future<void> readMyDogsAgain(WidgetRef ref) => readAgain(
    ref, _ownDogsProvider, () => ref.invalidate(_ownDogsProvider));

/// Reads My Dogs and the Archive again, at once, after this phone deleted a
/// dog for good (the realtime DELETE, A2, comes a moment later).
void refreshMyDogs(ProviderContainer app) {
  app.invalidate(_ownDogsProvider);
  app.invalidate(removedDogsProvider);
}

final _ownDogsProvider =
    StreamProvider<({String? uid, List<Dog> dogs})>((ref) {
  final uid = ref.watch(currentUserProvider)?.uid;
  if (uid == null) return Stream.value((uid: null, dogs: const <Dog>[]));
  return ref
      .watch(dogRepositoryProvider)
      .watchMyDogs(uid)
      .map((dogs) => (uid: uid, dogs: dogs));
});

/// The signed-in user's removed dogs (round 2): restorable for 30 days.
final removedDogsProvider = StreamProvider.autoDispose<List<Dog>>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return Stream.value(const <Dog>[]);
  return ref.watch(dogRepositoryProvider).watchRemovedDogs(user.uid);
});
