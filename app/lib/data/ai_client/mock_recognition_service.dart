import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dogs/dog.dart';
import '../scan/scan_result.dart';

/// Stand-in for the real AI service client (F-011). It fakes the
/// `POST /v1/analyze` round-trip: given the community of registered dogs, it
/// returns a plausible-looking match so the end-to-end "Meet Bruno" flow can be
/// demonstrated before the embedding pipeline (M2) exists.
///
/// This is DEMO recognition, not real identification. It compares nothing about
/// the photo — it cannot tell dogs apart. The UI labels every result as a mock.
/// When the AI client lands, this class is deleted and the provider below is
/// pointed at the real client; nothing else in the app changes.
class MockRecognitionService {
  MockRecognitionService({Random? random}) : _random = random ?? Random();

  final Random _random;

  /// Simulates network + inference latency so the scan flow's
  /// `analyzing → result` state machine is exercised for real.
  static const _fakeLatency = Duration(milliseconds: 1400);

  Future<ScanResult> identify({required List<Dog> candidates}) async {
    await Future<void>.delayed(_fakeLatency);

    if (candidates.isEmpty) {
      return const ScanResult(outcome: ScanOutcome.noMatch, band: ScanBand.low);
    }

    // Pick a registered dog and dress it in a believable confidence score.
    final dog = candidates[_random.nextInt(candidates.length)];
    final roll = _random.nextDouble();
    if (roll < 0.65) {
      return ScanResult(
        outcome: ScanOutcome.match,
        band: ScanBand.high,
        matchedDog: dog,
        score: 0.88 + _random.nextDouble() * 0.10, // 0.88–0.98
      );
    } else if (roll < 0.9) {
      return ScanResult(
        outcome: ScanOutcome.uncertain,
        band: ScanBand.mid,
        matchedDog: dog,
        score: 0.62 + _random.nextDouble() * 0.15, // 0.62–0.77
      );
    }
    return const ScanResult(outcome: ScanOutcome.noMatch, band: ScanBand.low);
  }
}

final recognitionServiceProvider = Provider<MockRecognitionService>(
  (ref) => MockRecognitionService(),
);
