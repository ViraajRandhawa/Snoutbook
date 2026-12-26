import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/images/dog_crop.dart';
import '../../../core/images/dog_vision.dart';
import '../../../core/location/location_service.dart';
import '../../../core/location/scan_place.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/scan/scan_result.dart';
import '../../my_dogs/application/my_dogs_providers.dart';
import 'area_round.dart';
import 'pick_round.dart';

/// The scan flow's state machine: `idle → analyzing → result` expressed as an
/// `AsyncValue<ScanResult?>` (null = idle). Calls the real AI client (F-011);
/// any failure (network, auth, malformed response) surfaces as the state
/// machine's error branch, rendered by the scan screen as a generic retry.
class ScanController extends AsyncNotifier<ScanResult?> {
  @override
  Future<ScanResult?> build() async => null;

  /// Runs a scan of [photo] against the current community of registered dogs.
  ///
  /// Where the dog is decides which dogs are offered (ADR-0038): [place] if
  /// given, else the phone's position, else [askPlace], which may ask the person
  /// to put a spot on the map. It is asked before sending, because the service
  /// needs the ~4.9 km cell. No answer is a scan without the signal — never an
  /// error, never a blocked scan. A gallery photo passes [askLocation] false:
  /// where the phone is now says nothing about where that photo was taken, so
  /// it has its own EXIF place or none (ADR-0029).
  /// It also passes [source] gallery: only a camera scan can record a meet on
  /// the pack board (ADR-0031).
  ///
  /// The phone looks first (ADR-0025): a photo it is sure has no usable dog is
  /// answered at once with no upload, and a dog it found is sent as a square
  /// crop with its box. [forceServer] ("Check it anyway") skips the phone's look
  /// and sends the whole photo, exactly as before ADR-0025.
  Future<void> analyze(
    Uint8List photo, {
    ScanPlace? place,
    bool askLocation = true,
    Future<ScanPlace?> Function()? askPlace,
    bool forceServer = false,
    ScanSource source = ScanSource.camera,
  }) async {
    final run = ++_run;
    state = const AsyncLoading<ScanResult?>();
    final result = await AsyncValue.guard<ScanResult?>(() async {
      var upload = photo;
      String? clientDetection;
      if (!forceServer) {
        final check = await ref.read(dogVisionProvider).check(photo);
        if (check.isRejection) {
          return ScanResult(
            outcome: ScanOutcome.rejected,
            rejectionReason: switch (check.verdict) {
              DogVerdict.tooSmall => RejectionReason.tooSmall,
              DogVerdict.tooBlurry => RejectionReason.tooBlurry,
              _ => RejectionReason.noDog,
            },
            checkedOnDevice: true,
          );
        }
        final box = check.box;
        if (check.verdict == DogVerdict.dog && box != null) {
          final crop = await _crop((jpeg: photo, box: box));
          if (crop != null) {
            upload = crop.jpeg;
            clientDetection = crop.clientDetection;
          }
        }
      }
      // The same photo again (Try again) was taken where it was the first
      // time; the phone may be somewhere else by now.
      final before = _located;
      var where = place ??
          (before != null && identical(before.photo, photo)
              ? before.place
              : askLocation
                  ? await ref.read(locationServiceProvider).currentPlace()
                  : null);
      if (run == _run && askPlace != null && !(where?.isExact ?? false)) {
        where = await askPlace() ?? where;
      }
      if (run == _run) _located = (photo: photo, place: where);
      if (run != _run) return null;
      final repo = ref.read(dogRepositoryProvider);
      // Only a head start for the round, which reads what it lacks itself:
      // a list that doesn't come is no reason to fail the scan (H7). The
      // area's round needs the person's own dogs (one without a pin is found
      // no other way), never the whole list: 200 dogs with a photo each, on
      // every scan (BUG-015).
      List<Dog> dogs;
      try {
        dogs = kAiMatching
            // Timing out the stream, not the future, cancels its subscription.
            ? await repo.watchDogs().timeout(_dogsWait).first
            : await _ownDogs();
      } on Object {
        dogs = const [];
      }
      if (run != _run) return null;
      if (!kAiMatching) {
        // Round 7: the person picks from the dogs around; the service only
        // keeps the crop under a receipt, so the pick can teach it later.
        // Nothing it computes reaches the screen, and the round doesn't wait
        // for it.
        final ticket = ref.read(aiClientProvider).labelTicket(
              photo: upload,
              geohash: where?.geohash,
              clientDetection: clientDetection,
              source: source,
            );
        // The service's gate still decides whether there is a dog: Android
        // has no check of its own, and the grid for a photo of a wall was
        // the answer (M14). A refusal turns the page into "no dog", now or
        // as soon as it comes.
        RejectionReason? refused;
        ScanResult rejected(RejectionReason r) =>
            ScanResult(outcome: ScanOutcome.rejected, rejectionReason: r);
        ticket.then<void>((_) {}, onError: (Object e) {
          if (e is! PhotoRejected) return;
          refused = e.reason;
          // Not once the person has answered: their pick stands (a pick
          // without a ticket earns nothing anyway).
          if (run == _run &&
              _answered != run &&
              (state.value?.round != null || state.error is AreaUnread)) {
            state = AsyncData(rejected(e.reason));
          }
        }).ignore();
        final PickRound round;
        try {
          round = await ref.read(areaRoundProvider)(where, dogs, ticket);
        } on AreaUnread {
          // Trying again won't put a dog in the photo.
          if (refused case final r?) return rejected(r);
          rethrow;
        }
        if (run != _run) return null;
        if (refused case final r?) return rejected(r);
        return ScanResult(outcome: ScanOutcome.noMatch, round: round);
      }
      final result = await ref.read(aiClientProvider).identify(
            photo: upload,
            candidates: dogs,
            lookup: repo.getDog,
            geohash: where?.geohash,
            clientDetection: clientDetection,
            source: source,
          );
      final offer = result.offer;
      if (offer == null || run != _run) return result;
      return result.withRound(
        await ref.read(pickRoundProvider)(offer, where, dogs),
      );
    });
    // A reset (tapping Scan again) or a newer scan came first: this answer
    // belongs to a photo nobody is looking at any more.
    if (run == _run) state = result;
  }

  /// Reads the dogs around the scan on the screen again, when some of them
  /// couldn't be read. The same scan goes on: nothing is sent, and what is
  /// shown stays until there is something better.
  Future<void> readAreaAgain() async {
    final run = _run;
    final answers = _answers;
    final before = state.value?.round;
    if (before == null) return;
    final PickRound round;
    try {
      round = await ref.read(areaRoundProvider)(
        before.place,
        await _ownDogs(),
        before.ticketLater ?? Future.value(before.offer.ticket),
      );
    } on Object {
      return; // Nothing at all this time.
    }
    // Another scan, a refused photo, or an answer came first.
    if (run != _run ||
        answers != _answers ||
        !identical(state.value?.round, before)) {
      return;
    }
    // Another part may have failed now: no dog on the screen goes for that.
    final ids = {for (final d in round.options) d.id};
    if (round.someUnread && !before.options.every((d) => ids.contains(d.id))) {
      return;
    }
    state = AsyncData(ScanResult(outcome: ScanOutcome.noMatch, round: round));
  }

  /// A crop failure only means the whole photo goes, as before.
  Future<ScanUpload?> _crop(ScanCropRequest request) async {
    try {
      return await ref.read(scanCropperProvider)(request);
    } on Object {
      return null;
    }
  }

  static const _dogsWait = Duration(seconds: 5);

  /// The list My Dogs already holds, so a scan reads nothing again.
  Future<List<Dog>> _ownDogs() {
    final got = Completer<List<Dog>>();
    final sub = ref.listen(myDogsProvider, (_, next) {
      if (!got.isCompleted && (next.hasValue || next.hasError)) {
        got.complete(next.value ?? const []);
      }
    }, fireImmediately: true);
    return got.future.timeout(_dogsWait).whenComplete(sub.close);
  }

  /// Counts scans and resets, so a late answer can't land on a fresh scan.
  int _run = 0;
  int _answered = -1;
  int _answers = 0;

  /// The photo last scanned and where it was taken; no place when neither the
  /// phone nor the person could say.
  ({Uint8List photo, ScanPlace? place})? _located;

  /// The person has started to answer this scan's round (a pick or Add dog):
  /// a late refusal from the service no longer takes the page away (M14).
  void answered() {
    _answered = _run;
    _answers++;
  }

  void reset() {
    _run++;
    _located = null;
    state = const AsyncData<ScanResult?>(null);
  }
}

final scanControllerProvider =
    AsyncNotifierProvider<ScanController, ScanResult?>(ScanController.new);
