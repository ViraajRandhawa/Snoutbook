import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dog_repository.dart';

/// Where a registration's photos go while the wizard is still open (ADR-0045).
///
/// Each photo is written the moment it is picked, as a draft photo doc under
/// the wizard's own dog id (`dogs/{dogId}/photos/{photoId}`, `draft: true`).
/// The dog doc does not exist yet, so the rules let nobody read it, and the AI
/// service never indexes a draft. Register then only flips `draft` off in its
/// batch. Drafts nobody registered are deleted by the app when the wizard is
/// left, and by the upkeep job after a day (`deploy/modal/draft_photos.py`).
abstract class DraftPhotoStore {
  /// A new photo id under [dogId], made on the phone.
  String newDraftPhotoId(String dogId);

  /// Writes [bytes] (re-encoded as for a registration) as draft photo
  /// [photoId]. Writing the same id again overwrites the same draft.
  Future<void> uploadDraftPhoto(String dogId, String photoId, Uint8List bytes,
      {required String uploadedBy});

  /// Deletes a draft. The rules refuse it for a photo that is no longer a
  /// draft, so this can never take a registered dog's photo away.
  Future<void> deleteDraftPhoto(String dogId, String photoId);

  /// Whether [dogId] has been registered (a dog doc this person can read).
  Future<bool> dogExists(String dogId);
}

/// The draft store, or null where the dog repository has none (the test
/// fakes) or cannot be made (widget tests with no Firebase app): then no
/// photo is sent early and Register writes them all, as before ADR-0045.
final draftPhotoStoreProvider = Provider<DraftPhotoStore?>((ref) {
  final DogRepository dogs;
  try {
    dogs = ref.watch(dogRepositoryProvider);
  } catch (_) {
    return null;
  }
  return dogs is DraftPhotoStore ? dogs as DraftPhotoStore : null;
});
