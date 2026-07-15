import '../dogs/dog.dart';

/// Confidence band as returned by the (future) identification pipeline.
enum ScanBand { high, mid, low }

/// Outcome of one scan — a subset of the `scans.outcome` vocabulary in
/// data-model.md relevant to the beta's mock recognition.
enum ScanOutcome { match, uncertain, noMatch }

/// The result the scan screen renders. Domain type produced by the recognition
/// service (mock in the beta, the AI client from F-011 onward).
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
  final double? score; // 0..1 similarity, as the service would return

  bool get isMock => true; // beta: recognition is always mocked (see below)
}
