import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/images/dog_crop.dart';
import '../../../core/images/dog_vision.dart';
import '../../../core/location/location_service.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/scan/scan_result.dart';

/// The scan flow's state machine: `idle → analyzing → result` expressed as an
/// `AsyncValue<ScanResult?>` (null = idle). Calls the real AI client (F-011);
/// any failure (network, auth, malformed response) surfaces as the state
/// machine's error branch, rendered by the scan screen as a generic retry.
class ScanController extends AsyncNotifier<ScanResult?> {
  @override
  Future<ScanResult?> build() async => null;

  /// Runs a scan of [photo] against the current community of registered dogs.
  ///
  /// Attaches the scanner's coarse location when the device will give one, which
  /// lets the service prefer dogs known to live around here (ADR-0008). Pass
  /// [geohash] explicitly to bypass the lookup; leave it null and the location
  /// service is asked, and a null answer from it is simply a scan without the
  /// signal — never an error, never a blocked scan. A gallery photo passes
  /// [askLocation] false: where the phone is now says nothing about where that
  /// photo was taken, so it sends its own EXIF cell or nothing (ADR-0029).
  /// It also passes [source] gallery: only a camera scan can record a meet on
  /// the pack board (ADR-0031).
  ///
  /// The phone looks first (ADR-0025): a photo it is sure has no usable dog is
  /// answered at once with no upload, and a dog it found is sent as a square
  /// crop with its box. [forceServer] ("Check it anyway") skips the phone's look
  /// and sends the whole photo, exactly as before ADR-0025.
  Future<void> analyze(
    Uint8List photo, {
    String? geohash,
    bool askLocation = true,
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
      final where = geohash ??
          (askLocation
              ? await ref.read(locationServiceProvider).currentGeohash()
              : null);
      final repo = ref.read(dogRepositoryProvider);
      final dogs = await repo.watchDogs().first;
      return ref.read(aiClientProvider).identify(
            photo: upload,
            candidates: dogs,
            lookup: repo.getDog,
            geohash: where,
            clientDetection: clientDetection,
            source: source,
          );
    });
    // A reset (tapping Scan again) or a newer scan came first: this answer
    // belongs to a photo nobody is looking at any more.
    if (run == _run) state = result;
  }

  /// A crop failure only means the whole photo goes, as before.
  Future<ScanUpload?> _crop(ScanCropRequest request) async {
    try {
      return await ref.read(scanCropperProvider)(request);
    } on Object {
      return null;
    }
  }

  /// Counts scans and resets, so a late answer can't land on a fresh scan.
  int _run = 0;

  void reset() {
    _run++;
    state = const AsyncData<ScanResult?>(null);
  }
}

final scanControllerProvider =
    AsyncNotifierProvider<ScanController, ScanResult?>(ScanController.new);
