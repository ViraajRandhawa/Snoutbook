import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/auth/app_user.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../auth/application/auth_controller.dart';
import 'register_wizard_controller.dart';

/// Drives the registration submit (S-07d confirm). `AsyncValue<void>` so the
/// button reflects loading/error by construction; the screen navigates on
/// success. A failure leaves the wizard's draft untouched (F-003 AC6) — retry
/// is just submitting the same draft again.
class RegisterController extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  /// True from the first line of [submit] until it ends. A plain flag, set
  /// before any await, so two taps in the same frame can't both get through.
  bool _busy = false;

  /// Draft ids this controller has already tried to save.
  final Set<String> _tried = {};

  /// Registers [draft] as the signed-in user and returns the new dog id, then
  /// starts a fresh wizard draft. Throws (surfaced through [state]) if there
  /// is no signed-in user, and [RegisterInProgress] if a submit is running.
  Future<String> submit(DogDraft draft) async {
    if (_busy) throw const RegisterInProgress();
    final AppUser? user = ref.read(authControllerProvider).value;
    if (user == null) {
      throw StateError('Must be signed in to register a dog.');
    }

    _busy = true;
    final progress = ref.read(registerProgressProvider.notifier);
    progress.set((saved: 0, total: draft.bodyPhotos.length));
    state = const AsyncLoading<void>();
    try {
      final dogs = ref.read(dogRepositoryProvider);
      final draftId = draft.dogId;
      // A retry of a draft that may already be saved (an earlier attempt can
      // fail here after the server has the batch). One read, and only on a
      // retry: if the dog is there, it is done.
      if (draftId != null &&
          !_tried.add(draftId) &&
          await dogs.getDog(draftId) != null) {
        state = const AsyncData<void>(null);
        ref.invalidate(registerWizardProvider);
        return draftId;
      }

      // The dog's place is the one picked in the wizard, never where the
      // phone is at this moment (round 3: people register dogs they are not
      // standing next to).
      final id = await dogs.registerDog(
        draft,
        registeredBy: user.uid,
        onPhotoSaved: (saved, total) =>
            progress.set((saved: saved, total: total)),
      );
      state = const AsyncData<void>(null);
      // The next dog starts from an empty form with a new id.
      ref.invalidate(registerWizardProvider);
      return id;
    } catch (error, stack) {
      state = AsyncError<void>(error, stack);
      rethrow;
    } finally {
      _busy = false;
    }
  }
}

/// How many of the draft's photos the server has confirmed during the current
/// (or last) submit. Null before the first submit.
typedef RegisterProgress = ({int saved, int total});

class RegisterProgressNotifier extends Notifier<RegisterProgress?> {
  @override
  RegisterProgress? build() => null;

  void set(RegisterProgress value) => state = value;
}

final registerProgressProvider =
    NotifierProvider<RegisterProgressNotifier, RegisterProgress?>(
        RegisterProgressNotifier.new);

/// A second submit while one is still running. Nothing was written.
class RegisterInProgress implements Exception {
  const RegisterInProgress();
}

final registerControllerProvider =
    AsyncNotifierProvider<RegisterController, void>(RegisterController.new);
