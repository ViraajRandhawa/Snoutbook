import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/ai_client/mock_recognition_service.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/scan/scan_result.dart';

/// The scan flow's state machine: `idle → analyzing → result` expressed as an
/// `AsyncValue<ScanResult?>` (null = idle). Mirrors the shape the real
/// identification flow will take (frontend.md); only the recognition source is
/// mocked in the beta.
class ScanController extends AsyncNotifier<ScanResult?> {
  @override
  Future<ScanResult?> build() async => null;

  /// Runs a scan against the current community of registered dogs.
  Future<void> analyze() async {
    state = const AsyncLoading<ScanResult?>();
    state = await AsyncValue.guard<ScanResult?>(() async {
      final dogs = await ref.read(dogRepositoryProvider).watchDogs().first;
      return ref.read(recognitionServiceProvider).identify(candidates: dogs);
    });
  }

  void reset() => state = const AsyncData<ScanResult?>(null);
}

final scanControllerProvider =
    AsyncNotifierProvider<ScanController, ScanResult?>(ScanController.new);
