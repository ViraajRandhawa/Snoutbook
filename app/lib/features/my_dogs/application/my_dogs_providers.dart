import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../auth/application/auth_controller.dart';

/// Dogs **this user registered** — the list scope-v1 actually sanctions
/// ("Minimal lists: My Dogs (registered by me)").
///
/// The beta shipped a browse-all "Community dogs" directory instead, which no
/// scope line authorized; ADR-0018 removed it. Filtering happens client-side
/// because `dogsProvider` is already streamed for the scan matcher — a second
/// `where('registeredBy')` query would double the reads to no benefit at pilot
/// scale.
///
/// This is a **UI scoping change, not an access control**: dogs remain
/// public-read by ADR-0012, and any client can still read every dog document.
/// If dog data should stop being public, that is a rules change and a new ADR —
/// not this provider.
final myDogsProvider = Provider<AsyncValue<List<Dog>>>((ref) {
  final user = ref.watch(currentUserProvider);
  return ref.watch(dogsProvider).whenData(
        (dogs) => user == null
            ? const <Dog>[]
            : dogs.where((d) => d.registeredBy == user.uid).toList(),
      );
});

/// The signed-in user's removed dogs (round 2): restorable for 30 days.
final removedDogsProvider = StreamProvider.autoDispose<List<Dog>>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return Stream.value(const <Dog>[]);
  return ref.watch(dogRepositoryProvider).watchRemovedDogs(user.uid);
});
