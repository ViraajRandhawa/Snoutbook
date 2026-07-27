import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/location/location_service.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../auth/application/auth_controller.dart';

/// Drives the registration submit (S-07d confirm). `AsyncValue<void>` so the
/// button reflects loading/error by construction; the screen navigates on
/// success. A failure leaves the wizard's draft untouched (F-003 AC6) — retry
/// is just submitting the same draft again.
class RegisterController extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  /// Registers [draft] as the signed-in user and returns the new dog id.
  /// Throws (surfaced through [state]) if there is no signed-in user.
  Future<String> submit(DogDraft draft) async {
    final AppUser? user = ref.read(authControllerProvider).value;
    if (user == null) {
      throw StateError('Must be signed in to register a dog.');
    }

    state = const AsyncLoading<void>();
    try {
      // Asked for here rather than earlier in the wizard so an abandoned draft
      // never triggers a permission prompt, and so the reading describes where
      // the dog actually was. A refusal or a device with location off yields
      // null and the dog registers exactly as before — location never gates
      // registration (F-003 AC2's "nothing blocks the wizard" spirit).
      final geohash =
          draft.geohash ?? await ref.read(locationServiceProvider).currentGeohash();
      final id = await ref
          .read(dogRepositoryProvider)
          .registerDog(
            DogDraft(
              details: draft.details,
              bodyPhotos: draft.bodyPhotos,
              nosePhotos: draft.nosePhotos,
              geohash: geohash,
            ),
            registeredBy: user.uid,
          );
      state = const AsyncData<void>(null);
      return id;
    } catch (error, stack) {
      state = AsyncError<void>(error, stack);
      rethrow;
    }
  }
}

final registerControllerProvider =
    AsyncNotifierProvider<RegisterController, void>(RegisterController.new);
