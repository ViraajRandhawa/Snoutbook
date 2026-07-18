import 'package:flutter_riverpod/flutter_riverpod.dart';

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
      final id = await ref
          .read(dogRepositoryProvider)
          .registerDog(draft, registeredBy: user.uid);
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
