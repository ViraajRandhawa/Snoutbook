import 'dart:typed_data';

import '../../core/location/scan_place.dart';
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
    this.rank,
    this.breedAgreement,
    this.confirmation,
    this.offer,
    this.round,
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

  /// [matchedDog]'s place in the service's ranking (0 = first) and its breed
  /// agreement (ADR-0036 §2), copied into a confirmation exactly as received.
  final int? rank;
  final double? breedAgreement;

  /// What the app needs to ask `Is this <name>?` (ADR-0036). Null when the
  /// service wrote no receipt, and then the app asks nothing.
  final ConfirmationTicket? confirmation;

  /// What the service sent for picking the dog (ADR-0038). Null from a service
  /// that doesn't know `pick=1`: the result is then shown as before.
  final PickOffer? offer;

  /// The dogs offered, worked out on the phone from [offer].
  final PickRound? round;

  ScanResult withRound(PickRound round) => ScanResult(
        outcome: outcome,
        band: band,
        matchedDog: matchedDog,
        score: score,
        rejectionReason: rejectionReason,
        nearby: nearby,
        serviceHadCandidates: serviceHadCandidates,
        others: others,
        checkedOnDevice: checkedOnDevice,
        meet: meet,
        rank: rank,
        breedAgreement: breedAgreement,
        confirmation: confirmation,
        offer: offer,
        round: round,
      );
}

/// What the service made of one dog of the area. Null score = no indexed photo.
typedef VisualScore = ({double? score, double? breedAgreement});

/// One row of `match.candidates`, as the receipt has it.
typedef OfferRow = ({double? score, int? rank, double? breedAgreement});

/// The pick part of an `/v1/analyze` answer (ADR-0038): everything the service
/// knows, none of which is shown before the person picks.
class PickOffer {
  const PickOffer({
    required this.area,
    required this.candidates,
    required this.modelId,
    this.areaKnown = true,
    this.areaTruncated = false,
    this.rows = const {},
    this.band,
    this.topDogId,
    this.topScore,
    this.ticket,
  });

  /// `match.areaScores` by dog id.
  final Map<String, VisualScore> area;

  /// Whether the answer had `areaScores` at all. An empty list means nobody
  /// lives around the place; a missing one means the service couldn't say.
  final bool areaKnown;

  /// `match.areaTruncated`: the area has more dogs than [area] lists.
  final bool areaTruncated;

  /// Every `match.candidates` row by dog id, also of dogs the phone's list
  /// doesn't hold: a pick repeats its dog's row exactly.
  final Map<String, OfferRow> rows;

  /// `match.candidates` this phone can show, best first, each with its rank.
  final List<ScanCandidate> candidates;
  final ScanBand? band;

  /// `match.top`: the service's guess, or null when nothing has a score.
  final String? topDogId;
  final double? topScore;
  final String modelId;

  /// Null when the service wrote no receipt: the pick is then not recorded.
  final ConfirmationTicket? ticket;

  /// The candidate row of [dogId], or null when it has none.
  OfferRow? rowOf(String dogId) =>
      rows[dogId] ??
      candidates
          .where((c) => c.dog.id == dogId)
          .map((c) => (
                score: c.score,
                rank: c.rank,
                breedAgreement: c.breedAgreement,
              ))
          .firstOrNull;
}

/// The options of one scan, in the order shown (ADR-0038).
class PickRound {
  const PickRound({
    required this.offer,
    required this.options,
    this.topName,
    this.place,
    this.complete = true,
    this.someUnread = false,
    this.ticketLater,
    this.metres = const {},
  });

  final PickOffer offer;

  /// Round 8: how far each pinned option's pin is from where the dog was
  /// seen, by dog id, for the tile's "120 M". Absent for a dog with no pin.
  final Map<String, double> metres;

  /// Round 7: the label ticket, still on its way while the person chooses.
  /// Null on a round-6 answer, where [PickOffer.ticket] came with the offer.
  final Future<ConfirmationTicket?>? ticketLater;

  /// The ticket to save a pick under, waiting at most [wait] for one that is
  /// still on its way. Null: the pick can't be kept as a label.
  Future<ConfirmationTicket?> ticket(
      {Duration wait = const Duration(seconds: 20)}) async {
    if (offer.ticket case final t?) return t;
    final later = ticketLater;
    if (later == null) return null;
    try {
      return await later.timeout(wait);
    } on Object {
      return null;
    }
  }
  final List<Dog> options;

  /// Whether the dogs here could really be checked. When not, no options does
  /// not mean no dogs.
  final bool complete;

  /// A read of the area failed, so a dog may be missing that reading it again
  /// could bring. Not the same as not [complete]: where more dogs live than
  /// one scan looks up, reading again brings no others. Always false on a
  /// round from the matching, which says it with [complete] alone.
  final bool someUnread;

  /// The name of the service's guess, for the reveal; null when there was no
  /// guess or the dog can't be read.
  final String? topName;

  /// Where the dog was seen, to start Add Dog at. Never sent.
  final ScanPlace? place;

  /// Whether nobody on file can be said to live here. Not so while the service
  /// named a dog that isn't offered: its pin may have run out, or the match may
  /// be too weak to show.
  bool get nobodyHere =>
      complete &&
      options.isEmpty &&
      offer.area.isEmpty &&
      offer.rows.isEmpty &&
      offer.candidates.isEmpty;

  /// The same round offering [options].
  PickRound withOptions(List<Dog> options) => PickRound(
        offer: offer,
        options: options,
        topName: topName,
        place: place,
        complete: complete,
        someUnread: someUnread,
        ticketLater: ticketLater,
        metres: metres,
      );
}

/// The response's `confirmation` block plus the scan facts a confirmation
/// must repeat (ADR-0036 §2–3). [crop] is the service's own crop, decoded from
/// base64 and never re-encoded: the service checks its hash.
class ConfirmationTicket {
  const ConfirmationTicket({
    required this.scanId,
    required this.crop,
    required this.breedTop3,
    required this.pipelineVersion,
  });

  final String scanId;
  final Uint8List crop;

  /// The response's `breed.top`, as `{label, confidence}` maps; `[]` if absent.
  final List<Map<String, Object?>> breedTop3;
  final String pipelineVersion;
}

/// What other people did with the same dog this week (round 7), from the
/// `dog` block of `POST /v1/meets`: counted by people, never by the AI.
class DogWeek {
  const DogWeek({required this.weekPickers, required this.firstThisWeek});

  /// Other people who picked this dog this week, the caller left out.
  final int weekPickers;

  /// Nobody else picked this dog this week before the caller.
  final bool firstThisWeek;

  static DogWeek? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final n = raw['weekPickers'];
    if (n is! num) return null;
    return DogWeek(
      weekPickers: n.toInt().clamp(0, 1 << 30),
      firstThisWeek: raw['firstThisWeek'] == true,
    );
  }
}

/// The answer to a saved pick: its meet, if it earned one, and the dog's week.
typedef PickAnswer = ({MeetSlip? meet, DogWeek? dog});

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
  const ScanCandidate({
    required this.dog,
    this.score,
    this.nearby,
    this.rank,
    this.breedAgreement,
  });

  final Dog dog;
  final double? score; // 0..1 similarity
  final bool? nearby; // null = unknown, see [ScanResult.nearby]
  final int? rank; // place in the service's ranking, 0 = first
  final double? breedAgreement; // 0..1, null = unknown (ADR-0036)
}
