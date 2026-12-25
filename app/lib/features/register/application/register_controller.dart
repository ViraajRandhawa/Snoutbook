import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../data/confirmations/scan_confirmation.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin.dart' show DogKind;
import '../../../data/map/map_pin_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../dog_profile/presentation/dog_profile_screen.dart'
    show dogByIdProvider;
import '../../map/data/pin_cache.dart';
import 'photo_upload_queue.dart';
import 'register_wizard_controller.dart';

/// A draft but its photos, to tell whether the form was changed.
typedef _Words = ({Object text, DogKind? kind, String? pinCell});

_Words _wordsOf(DogDraft draft) {
  final d = draft.details;
  return (
    text: (
      (d.name, d.sex, d.ageBand, d.earNotch, d.collar),
      (d.temperamentTags.join(' '), d.notes, d.breedLabel),
      (d.areaLabel, d.city, draft.geohash, draft.placeSource),
    ),
    kind: d.kind,
    pinCell: draft.pinCell,
  );
}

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

  /// What the server may hold of each draft: the words of every try whose
  /// answer never came.
  final Map<String, Set<_Words>> _maySay = {};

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
      // retry: if the dog is there, it is done, but for what was changed
      // since.
      if (draftId != null &&
          !_tried.add(draftId) &&
          await dogs.getDog(draftId) != null) {
        uploads.registered(draftId);
        await _saveChanges(draftId, draft);
        state = const AsyncData<void>(null);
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
      // The dog is there. An earlier try can have landed just before this
      // one, which then changed nothing.
      registerSent = false;
      uploads.registered(id);
      await _saveChanges(id, draft);
      state = const AsyncData<void>(null);
      _finish(draft, id, prefill);
      return id;
    } catch (error, stack) {
      // register_dog sent and not answered (timed out, or the connection
      // dropped: IOClient reports a SocketException as a ClientException), so
      // it may still commit (#125 review). A server answer is never unknown.
      unknown = registerSent &&
          (error is TimeoutException || error is http.ClientException);
      if (unknown && draft.dogId != null) {
        (_maySay[draft.dogId!] ??= {}).add(_wordsOf(draft));
      }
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

  /// An earlier try whose answer never came may have saved the dog, and the
  /// form may have been corrected since: what it says now is what counts. Its
  /// photos stay the ones that try sent.
  Future<void> _saveChanges(String dogId, DogDraft draft) async {
    final words = _wordsOf(draft);
    final maySay = _maySay[dogId] ?? const <_Words>{};
    final old = maySay.difference({words});
    if (old.isEmpty) return;
    // From here on it may be saved in part.
    _maySay[dogId] = {...maySay, words};
    final dogs = ref.read(dogRepositoryProvider);
    final pins = ref.read(mapPinRepositoryProvider);
    final pinCell = draft.pinCell;
    final cell = pinCell ?? draft.geohash;
    final source = draft.placeSource;
    final place = cell == null || source == null
        ? null
        : HomePlace(
            cell: cell,
            source: source.legacyHomeSource,
            placeSource: source,
            evidence: draft.placeEvidence,
          );
    await dogs.updateDetails(dogId, draft.details, place: place);
    if (pinCell == null) {
      if (old.any((w) => w.pinCell != null)) {
        await pins.remove(dogId);
        ref.read(pinCacheProvider).changed(dogId, off: true);
      }
    } else if (old.any((w) => w.pinCell != pinCell || w.kind != words.kind)) {
      // Read after the update: with a new kind the server took the pin away.
      final dog = await dogs.getDog(dogId);
      if (dog != null && place != null) await pins.place(dog, place);
    }
    _maySay[dogId] = {words};
    ref.invalidate(dogByIdProvider(dogId));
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
