import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  Future<void> analyze(Uint8List photo, {String? geohash}) async {
    state = const AsyncLoading<ScanResult?>();
    state = await AsyncValue.guard<ScanResult?>(() async {
      final dogs = await ref.read(dogRepositoryProvider).watchDogs().first;
      return ref
          .read(aiClientProvider)
          .identify(photo: photo, candidates: dogs, geohash: geohash);
    });
  }

  void reset() => state = const AsyncData<ScanResult?>(null);
}

final scanControllerProvider =
    AsyncNotifierProvider<ScanController, ScanResult?>(ScanController.new);
