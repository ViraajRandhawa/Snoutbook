import '../dogs/dog.dart';

/// Confidence band as returned by the (future) identification pipeline.
enum ScanBand { high, mid, low }

/// Outcome of one scan — a subset of the `scans.outcome` vocabulary in
/// data-model.md. [rejected] is the quality gate turning away the photo
/// itself (no dog found, or too blurry/small); the other four all mean a dog
/// *was* found, and differ only in how strongly we may speak about who it is.
///
/// [weak] is ADR-0019's addition: the `low` band now still carries the closest
/// registered dog, so a scan ends on "closest we know, probably not them —
/// want to introduce us?" rather than a dead end. [noMatch] survives for the
/// one case where there is genuinely nobody to show: an empty gallery.
enum ScanOutcome { match, uncertain, weak, noMatch, rejected }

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
    this.serviceHadCandidates = false,
    this.others = const [],
    this.checkedOnDevice = false,
    this.meet,
  });

  final ScanOutcome outcome;
  final ScanBand? band; // null for [ScanOutcome.rejected] — no detection ran
  final Dog? matchedDog;

  /// Only meaningful on [ScanOutcome.noMatch]: true when the *service* ranked
  /// candidates but this device couldn't resolve any of them to a dog it knows.
  ///
  /// Two very different situations used to collapse into one message
  /// (BUG-016). "Nobody has been introduced around here" is right for an empty
  /// gallery and wrong — actively misleading — when the gallery is full and
  /// this phone's list is merely stale.
  final bool serviceHadCandidates;
  final double? score; // 0..1 similarity, as the service returns it
  final RejectionReason? rejectionReason; // set only for [ScanOutcome.rejected]

  /// Whether the matched dog's approximate home area is near where this scan
  /// happened. **Null means unknown**, not "far": either this scan carried no
  /// location or the dog has none on file. Rendered only when true — "usually
  /// seen around here" is a helpful corroboration, whereas showing "not from
  /// around here" would turn a missing signal into an accusation.
  final bool? nearby;

  /// The service's other candidates (up to two) after [matchedDog], best
  /// first, limited to dogs this device can show. They let an unsure scan say
  /// "a few dogs look like this" instead of hiding a plausible dog. Never used
  /// on a confident [ScanOutcome.match]: the service vouched for one dog only.
  final List<ScanCandidate> others;

  /// True when the phone itself turned the photo away (no dog, too small, too
  /// blurry) without asking the AI service (ADR-0025). The phone's detector can
  /// miss a dog the service would find, so such a result offers "Check it
  /// anyway", which sends the photo to the service.
  final bool checkedOnDevice;

  /// What this scan earned on the pack board (ADR-0031), when it earned
  /// anything: a confident camera scan of someone else's dog, met for the
  /// first time. Null for everything else, which shows no slip at all.
  final MeetSlip? meet;
}

/// A meet the service recorded: [points] it earned and whether this person is
/// the first ever to meet the dog.
class MeetSlip {
  const MeetSlip({required this.dogId, required this.points, required this.first});

  final String dogId;
  final int points;
  final bool first;

  static MeetSlip? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final dogId = raw['dogId'];
    final points = raw['points'];
    if (dogId is! String || points is! num) return null;
    return MeetSlip(dogId: dogId, points: points.toInt(), first: raw['first'] == true);
  }
}

/// One dog the service ranked, as the scan result shows it.
class ScanCandidate {
  const ScanCandidate({required this.dog, this.score, this.nearby});

  final Dog dog;
  final double? score; // 0..1 similarity
  final bool? nearby; // null = unknown, see [ScanResult.nearby]
}
