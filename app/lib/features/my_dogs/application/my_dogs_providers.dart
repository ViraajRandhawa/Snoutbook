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
  return uid == null
      ? const AsyncData(<Dog>[])
      : ref.watch(_ownDogsProvider(uid)).told;
});

/// The list shown is the one read before: reading it again failed.
final myDogsOutdatedProvider = Provider<bool>((ref) {
  final uid = ref.watch(currentUserProvider)?.uid;
  if (uid == null) return false;
  return ref.watch(_ownDogsProvider(uid)
      .select((read) => read.hasError && read.hasValue));
});

/// For Try again on My dogs: done once they have been read once more.
Future<void> readMyDogsAgain(WidgetRef ref) async {
  final uid = ref.read(currentUserProvider)?.uid;
  if (uid == null) return;
  await readAgain(ref, _ownDogsProvider(uid),
      () => refreshMyDogs(ProviderScope.containerOf(ref.context)));
}

/// Reads My Dogs and the Archive again, at once, after this phone deleted a
/// dog for good (the realtime DELETE, A2, comes a moment later).
void refreshMyDogs(ProviderContainer app) {
  app.invalidate(_ownDogsProvider);
  app.invalidate(removedDogsProvider);
}

/// By person, so one account's dogs or failed read never pass for the next
/// one's.
final _ownDogsProvider = StreamProvider.autoDispose.family<List<Dog>, String>(
    (ref, uid) => ref.watch(dogRepositoryProvider).watchMyDogs(uid));

/// The signed-in user's removed dogs (round 2): restorable for 30 days.
final removedDogsProvider = StreamProvider.autoDispose<List<Dog>>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return Stream.value(const <Dog>[]);
  return ref.watch(dogRepositoryProvider).watchRemovedDogs(user.uid);
});
