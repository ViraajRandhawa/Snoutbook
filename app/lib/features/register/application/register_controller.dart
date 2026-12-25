import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../data/confirmations/scan_confirmation.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../map/data/pin_cache.dart';
import 'photo_upload_queue.dart';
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
    final prefill = ref.read(addDogPrefillProvider);
    final progress = ref.read(registerProgressProvider.notifier);
    progress.set((saved: 0, total: draft.bodyPhotos.length));
    state = const AsyncLoading<void>();
    var registerSent = false, unknown = false;
    try {
      final dogs = ref.read(dogRepositoryProvider);
      final uploads = ref.read(photoUploadQueueProvider);
      final draftId = draft.dogId;
      // A retry of a draft that may already be saved (an earlier attempt can
      // fail here after the server has the batch). One read, and only on a
      // retry: if the dog is there, it is done.
      if (draftId != null &&
          !_tried.add(draftId) &&
          await dogs.getDog(draftId) != null) {
        state = const AsyncData<void>(null);
        uploads.registered(draftId);
        _finish(draft, draftId, prefill);
        return draftId;
      }

      // The photos were sent as they were picked (ADR-0045): wait only for
      // those still on their way. A photo that could not be sent comes back
      // null and is written below, as before early upload.
      final uploaded = draftId == null
          ? const <String?>[]
          : await uploads.settle(draftId, draft.bodyPhotos,
              onUploaded: (n) =>
                  progress.set((saved: n, total: draft.bodyPhotos.length)));

      // The dog's place is the one picked in the wizard, never where the
      // phone is at this moment (round 3: people register dogs they are not
      // standing next to).
      registerSent = true;
      final id = await dogs.registerDog(
        draft.withUploaded(uploaded,
            strays: draftId == null ? const [] : uploads.strays(draftId, uploaded)),
        registeredBy: user.uid,
        onPhotoSaved: (saved, total) =>
            progress.set((saved: saved, total: total)),
      );
      state = const AsyncData<void>(null);
      uploads.registered(id);
      _finish(draft, id, prefill);
      return id;
    } catch (error, stack) {
      // register_dog sent and not answered (timed out, or the connection
      // dropped: IOClient reports a SocketException as a ClientException), so
      // it may still commit (#125 review). A server answer is never unknown.
      unknown = registerSent &&
          (error is TimeoutException || error is http.ClientException);
      state = AsyncError<void>(error, stack);
      rethrow;
    } finally {
      _busy = false;
      final draftId = draft.dogId;
      if (draftId != null) {
        ref
            .read(photoUploadQueueProvider)
            .registerEnded(draftId, outcomeUnknown: unknown);
      }
    }
  }

  /// Tells the map, links the scan this draft came from ([prefill], as it was
  /// at the tap) to the new dog, best effort, and starts the next dog from an
  /// empty form with a new id.
  void _finish(DogDraft draft, String dogId, AddDogPrefill? prefill) {
    ref.read(pinCacheProvider).changed(dogId);
    final scanId = prefill?.scanId;
    // Only while the scan's photo is still one of this dog's.
    if (scanId != null &&
        draft.bodyPhotos.any((p) => identical(p, prefill!.photo))) {
      ref
          .read(confirmationRepositoryProvider)
          .linkNewDog(scanId: scanId, dogId: dogId)
          .ignore();
    }
    // Add dog was left while this ran, and another dog started: that form is
    // not this dog's to clear.
    if (ref.exists(registerWizardProvider) &&
        ref.read(registerWizardProvider).draftId != draft.dogId) {
      return;
    }
    ref.read(addDogPrefillProvider.notifier).set(null);
    ref.invalidate(registerWizardProvider);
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
