import 'package:flutter_riverpod/flutter_riverpod.dart';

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
final myDogsProvider = Provider<AsyncValue<List<Dog>>>(
    (ref) => ref.watch(_ownDogsProvider));

/// Reads My Dogs and the Archive again. Their realtime channels are filtered
/// on the owner, and Supabase sends no DELETE events to a filtered channel,
/// so a dog deleted for good would otherwise stay listed.
void refreshMyDogs(WidgetRef ref) {
  ref.invalidate(_ownDogsProvider);
  ref.invalidate(removedDogsProvider);
}

/// [refreshMyDogs] for code that runs after its widget may be gone: pass the
/// container read before the await.
void refreshMyDogsIn(ProviderContainer scope) {
  scope.invalidate(_ownDogsProvider);
  scope.invalidate(removedDogsProvider);
}

final _ownDogsProvider = StreamProvider<List<Dog>>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return Stream.value(const <Dog>[]);
  return ref.watch(dogRepositoryProvider).watchMyDogs(user.uid);
});

/// The signed-in user's removed dogs (round 2): restorable for 30 days.
final removedDogsProvider = StreamProvider.autoDispose<List<Dog>>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return Stream.value(const <Dog>[]);
  return ref.watch(dogRepositoryProvider).watchRemovedDogs(user.uid);
});
