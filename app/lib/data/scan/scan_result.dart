import '../dogs/dog.dart';

/// Confidence band as returned by the (future) identification pipeline.
enum ScanBand { high, mid, low }

/// Outcome of one scan — a subset of the `scans.outcome` vocabulary in
/// data-model.md relevant to the beta's mock recognition.
enum ScanOutcome { match, uncertain, noMatch }

/// The result the scan screen renders — produced by the real AI client
/// (F-011) from the service's `/v1/analyze` response.
class ScanResult {
  const ScanResult({
    required this.outcome,
    required this.band,
    this.matchedDog,
    this.score,
  });

  final ScanOutcome outcome;
  final ScanBand band;
  final Dog? matchedDog;
  final double? score; // 0..1 similarity, as the service returns it
}
