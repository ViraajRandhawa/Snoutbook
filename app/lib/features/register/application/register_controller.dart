import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../data/confirmations/scan_confirmation.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../dog_profile/presentation/dog_profile_screen.dart'
    show dogByIdProvider;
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
      // retry: if the dog is there, it is done, but for what was changed
      // since.
      final again = draftId != null && !_tried.add(draftId);
      final there = again ? await dogs.getDog(draftId) : null;
      if (again && there != null) {
        uploads.registered(draftId);
        await _saveChanges(there, draft);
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
      registerSent = false;
      uploads.registered(id);
      if (again) {
        // An earlier try can have landed just before this one, which then
        // changed nothing.
        await _saveChanges(null, draft, id);
      }
      state = const AsyncData<void>(null);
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

  /// [_correct] for a dog that is saved, whatever happens here: what goes
  /// wrong is thrown as [ChangesNotSaved]. Reads the dog [id] if there is no
  /// [dog] yet.
  Future<void> _saveChanges(Dog? dog, DogDraft draft, [String? id]) async {
    try {
      final saved = dog ?? await ref.read(dogRepositoryProvider).getDog(id!);
      if (saved != null) await _correct(saved, draft);
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(ChangesNotSaved(error), stack);
    }
  }

  /// Makes [dog], as the server has it, say what the form says now: an
  /// earlier try whose answer never came may have saved it, and the form may
  /// have been corrected since. Only what differs is written. Its photos stay
  /// the ones that try sent.
  Future<void> _correct(Dog dog, DogDraft draft) async {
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
    if (!_says(dog, draft)) {
      await dogs.updateDetails(dog.id, draft.details, place: place);
      ref.invalidate(dogByIdProvider(dog.id));
    }
    // Read after that: a new place moves the pin, a new kind takes it away.
    final pin = await _firstOf(pins.watchPin(dog.id));
    if (pinCell == null) {
      if (pin != null) await pins.remove(dog.id);
      // Also when the new kind took it away: this phone may still draw it.
      ref.read(pinCacheProvider).changed(dog.id, off: true);
    } else if (pin?.cell != pinCell && place != null) {
      final now = await dogs.getDog(dog.id);
      if (now != null) await pins.place(now, place);
    }
  }

  /// The first of [values]. Unlike [Stream.first] it doesn't wait for the live
  /// channel behind them to close, which can take long on a bad connection.
  static Future<T> _firstOf<T>(Stream<T> values) {
    final first = Completer<T>();
    final live = values.listen((value) {
      if (!first.isCompleted) first.complete(value);
    }, onError: (Object error, StackTrace stack) {
      if (!first.isCompleted) first.completeError(error, stack);
    });
    return first.future
        .timeout(const Duration(seconds: 10))
        .whenComplete(() => unawaited(live.cancel()));
  }

  static bool _says(Dog dog, DogDraft draft) {
    final d = draft.details;
    return dog.name == d.name &&
        dog.sex == d.sex &&
        dog.ageBand == d.ageBand &&
        dog.earNotch == d.earNotch &&
        dog.collar == d.collar &&
        listEquals(dog.temperamentTags, d.temperamentTags) &&
        dog.notes == d.notes &&
        dog.breedLabel == d.breedLabel &&
        dog.areaLabel == d.areaLabel &&
        dog.city == d.city &&
        dog.kind == d.kind &&
        dog.approxGeohash == draft.geohash &&
        dog.placeSource == draft.placeSource;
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

/// The dog is on the server from an earlier Add, but what was changed in the
/// form since may not be, because of [cause]. The same Add again saves it.
class ChangesNotSaved implements Exception {
  const ChangesNotSaved(this.cause);

  final Object cause;

  @override
  String toString() => 'ChangesNotSaved: $cause';
}

final registerControllerProvider =
    AsyncNotifierProvider<RegisterController, void>(RegisterController.new);
