import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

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

  /// Drafts whose Add got no answer: their dog may be saved ([_mayBeSaved]).
  final Set<String> _unanswered = {};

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
      // A retry of a draft that may already be saved. One read, and only on
      // such a retry: if the dog is there, it is done, but for what was
      // changed since.
      final again = draftId != null && _unanswered.contains(draftId);
      final there = again ? await dogs.getDog(draftId) : null;
      if (again && there != null) {
        uploads.registered(draftId);
        _tellOthers(draft, draftId, prefill);
        await _saveChanges(draftId, draft, there);
        state = const AsyncData<void>(null);
        _finish(draft);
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
      _tellOthers(draft, id, prefill);
      // An earlier try can have landed just before this one, which then
      // changed nothing.
      if (again) await _saveChanges(id, draft);
      state = const AsyncData<void>(null);
      _finish(draft);
      return id;
    } catch (error, stack) {
      unknown = registerSent && _mayBeSaved(error);
      if (unknown) _unanswered.addAll([?draft.dogId]);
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

  /// Whether register_dog, sent and ended in [error], may still have saved the
  /// dog: it timed out, the connection dropped (IOClient reports a
  /// SocketException as a ClientException), a gateway gave up on it (#125
  /// review), or the database connection broke. The server's own answer is
  /// never unknown.
  static bool _mayBeSaved(Object error) =>
      error is TimeoutException ||
      error is http.ClientException ||
      // An HTTP status, or a broken connection as PostgREST (PGRST00x) and
      // Postgres (class 08, 57P0x) name it.
      (error is PostgrestException &&
          RegExp(r'^(5\d\d|PGRST00\d|08...|57P0\d)$')
              .hasMatch(error.code ?? ''));

  /// [_correct] for the dog [id], which is saved whatever happens here: what
  /// goes wrong is thrown as [ChangesNotSaved].
  Future<void> _saveChanges(String id, DogDraft draft, [Dog? dog]) async {
    try {
      final saved = dog ?? await ref.read(dogRepositoryProvider).getDog(id);
      if (saved != null) await _correct(saved, draft);
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(ChangesNotSaved(error), stack);
    } finally {
      // Also after an error: a change can be saved without an answer.
      ref.read(pinCacheProvider).changed(id);
      ref.invalidate(dogByIdProvider(id));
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
    // First, whatever becomes of the rest: off the map is off the map.
    if (pinCell == null) {
      await pins.remove(dog.id);
      ref.read(pinCacheProvider).changed(dog.id, off: true);
    }
    if (!_says(dog, draft)) {
      await dogs.updateDetails(dog.id, draft.details, place: place);
    }
    if (pinCell == null || place == null) return;
    // Read after that: a new place moves the pin, a new kind takes it away.
    final pin = await _firstOf(pins.watchPin(dog.id));
    if (pin?.cell == pinCell) return;
    final now = await dogs.getDog(dog.id);
    if (now != null) await pins.place(now, place);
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

  /// The dog [dogId] is saved: tells the map, and links the scan this draft
  /// came from ([prefill], as it was at the tap) to it, best effort.
  void _tellOthers(DogDraft draft, String dogId, AddDogPrefill? prefill) {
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
  }

  /// Starts the next dog from an empty form with a new id.
  void _finish(DogDraft draft) {
    _unanswered.remove(draft.dogId);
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
