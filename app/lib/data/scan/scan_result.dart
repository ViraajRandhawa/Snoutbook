import '../dogs/dog.dart';

/// Confidence band as returned by the (future) identification pipeline.
enum ScanBand { high, mid, low }

/// Outcome of one scan — a subset of the `scans.outcome` vocabulary in
/// data-model.md. [rejected] is the quality gate turning away the photo
/// itself (no dog found, or too blurry/small) — distinct from [noMatch],
/// which means a dog *was* found but isn't in the registered gallery yet.
enum ScanOutcome { match, uncertain, noMatch, rejected }

/// Why the quality gate rejected a photo (api-spec.md's `NO_DOG_DETECTED` /
/// `LOW_QUALITY` error codes) — drives which retake tip the UI shows.
enum RejectionReason { noDog, tooBlurry, tooSmall, unknown }

/// The result the scan screen renders — produced by the real AI client
/// (F-011) from the service's `/v1/analyze` response.
class ScanResult {
  const ScanResult({
    required this.outcome,
    this.band,
    this.matchedDog,
    this.score,
    this.rejectionReason,
    this.nearby,
  });

  final ScanOutcome outcome;
  final ScanBand? band; // null for [ScanOutcome.rejected] — no detection ran
  final Dog? matchedDog;
  final double? score; // 0..1 similarity, as the service returns it
  final RejectionReason? rejectionReason; // set only for [ScanOutcome.rejected]

  /// Whether the matched dog's approximate home area is near where this scan
  /// happened. **Null means unknown**, not "far": either this scan carried no
  /// location or the dog has none on file. Rendered only when true — "usually
  /// seen around here" is a helpful corroboration, whereas showing "not from
  /// around here" would turn a missing signal into an accusation.
  final bool? nearby;
}
