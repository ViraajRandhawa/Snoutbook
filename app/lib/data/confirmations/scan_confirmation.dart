import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/env/app_version.dart';
import '../dogs/dog.dart';
import '../dogs/dog_repository.dart' show firestoreProvider;
import '../scan/scan_result.dart';
import '../../core/env/backend.dart';
import '../supabase/client.dart';
import '../supabase/supabase_confirmation_repository.dart';

/// "Is this Fofo? Yes / No" after a scan, stored as `scanConfirmations/{scanId}`
/// (ADR-0036 §3). An owner's "yes" counts at once; anyone else's waits for
/// Snoutbook's review (the admin only, Vortex's ruling 2026-11-25). A "no"
/// keeps no picture and is never reviewed.
///
/// This type does not carry `confirmerUid`: who confirmed never reaches the UI
/// (ADR-0036 §6).
class ScanConfirmation {
  const ScanConfirmation({
    required this.id,
    required this.dogId,
    required this.status,
    this.crop,
    this.score,
    this.breedAgreement,
    this.createdAt,
    this.isPick = false,
    this.trainingOk = false,
  });

  final String id;
  final String dogId;
  final ConfirmationStatus status;
  final Uint8List? crop;
  final double? score;
  final double? breedAgreement;
  final DateTime? createdAt;

  /// Whether the person who picked let the photo teach Snoutbook. Missing, as
  /// in every document from before the opt-in, means no.
  final bool trainingOk;

  /// Whether this came from the pick screen (ADR-0038).
  final bool isPick;

  /// Whether the photo may teach Snoutbook once approved: no photo without the
  /// opt-in does, whatever kind of answer it came with (ADR-0040).
  bool get mayTeach => trainingOk;

  static ScanConfirmation fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) =>
      fromMap(doc.id, doc.data() ?? const <String, dynamic>{});

  /// [data] in the Firestore document's shape; the Supabase build maps its
  /// rows onto it, with `crop` as bytes.
  static ScanConfirmation fromMap(String id, Map<String, dynamic> data) {
    final scan = data['scan'] is Map
        ? data['scan'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final crop = data['crop'];
    final created = data['createdAt'];
    return ScanConfirmation(
      id: id,
      dogId: data['dogId'] as String? ?? '',
      status: ConfirmationStatus.parse(data['status']),
      crop: crop is Blob ? crop.bytes : (crop is Uint8List ? crop : null),
      score: (scan['score'] as num?)?.toDouble(),
      breedAgreement: (scan['breedAgreement'] as num?)?.toDouble(),
      createdAt: dateOf(created),
      isPick: data.containsKey('pick'),
      trainingOk: parseTrainingOk(data),
    );
  }
}

/// Only a stored `true` counts as the opt-in.
bool parseTrainingOk(Map<String, dynamic> data) => data['trainingOk'] == true;

enum ConfirmationStatus {
  approved,
  pending,
  rejected;

  static ConfirmationStatus parse(Object? raw) => switch (raw) {
        'approved' => approved,
        'rejected' => rejected,
        _ => pending,
      };
}

/// What the reviewer screen shows about breeds (ADR-0036 §2): at least 0.25
/// is the breed gate's own "same breed" cut-off.
enum BreedAgreement {
  same('Same breed'),
  differs('Breeds differ'),
  unknown('Breed unknown');

  const BreedAgreement(this.label);
  final String label;

  static BreedAgreement of(double? v) => v == null
      ? unknown
      : v >= 0.25
          ? same
          : differs;
}

/// The maximum pending confirmations per person per UTC day (`confirmQuota`).
const kPendingPerDay = 20;

abstract class ConfirmationRepository {
  /// Records [yes] or no about [dog], the row the person was asked about.
  /// Throws when the rules refuse it (receipt expired, quota used up).
  Future<void> answer({
    required String uid,
    required Dog dog,
    required bool yes,
    required ConfirmationTicket ticket,
    required int rank,
    required double score,
    double? breedAgreement,
  });

  /// Records the dog picked from [round], or with [dog] null that it was none
  /// of them (ADR-0038). [trainingOk] is whether the person lets the photo
  /// teach Snoutbook. Throws like [answer], or [QuotaUsedUp], or
  /// [AlreadyPicked]; a pick that was already saved just as it is now succeeds.
  Future<void> pick({
    required String uid,
    required Dog? dog,
    required PickRound round,
    required ConfirmationTicket ticket,
    bool trainingOk = false,
  });

  /// Says which dog a "none of these" scan was registered as, once.
  Future<void> linkNewDog({required String scanId, required String dogId});

  /// [uid]'s latest picks, newest first.
  Future<List<PickRecord>> myPicks(String uid);

  /// Every pending "yes" confirmation, newest first. Admin only.
  Stream<List<ScanConfirmation>> watchToReview();

  /// Approved "yes" photos of [dogId] that its owner [uid] confirmed.
  Stream<List<ScanConfirmation>> watchLearned({
    required String dogId,
    required String uid,
  });

  /// Approves or rejects a pending confirmation, see [reviewUpdate].
  Future<void> review({
    required ScanConfirmation item,
    required String uid,
    required bool approve,
  });

  /// Deletes a confirmation (Remove in Learned photos).
  Future<void> remove(String id);

  /// Whether the signed-in person has the `admin == true` claim.
  Future<bool> isAdmin();
}

class FirestoreConfirmationRepository implements ConfirmationRepository {
  FirestoreConfirmationRepository(this._db, ClaimsReader claims)
      : _admin = AdminCheck(claims);

  final FirebaseFirestore _db;
  final AdminCheck _admin;

  CollectionReference<Map<String, dynamic>> get _col =>
      _db.collection('scanConfirmations');

  @override
  Future<void> answer({
    required String uid,
    required Dog dog,
    required bool yes,
    required ConfirmationTicket ticket,
    required int rank,
    required double score,
    double? breedAgreement,
  }) async {
    final doc = _col.doc(ticket.scanId);
    final owner = dog.registeredBy == uid;
    final data = confirmationCreate(
      uid: uid,
      dog: dog,
      yes: yes,
      ticket: ticket,
      rank: rank,
      score: score,
      breedAgreement: breedAgreement,
      createdAt: FieldValue.serverTimestamp(),
    );
    if (!yes || owner) {
      await doc.set(data);
      return;
    }
    await _createPending(doc, data, uid);
  }

  /// The pending create and the day's quota go together, and the rules check
  /// each against the other (ADR-0036 §3).
  Future<void> _createPending(
    DocumentReference<Map<String, dynamic>> doc,
    Map<String, Object?> data,
    String uid,
  ) {
    final quotaRef = _db.collection('confirmQuota').doc(uid);
    return _db.runTransaction((tx) async {
      final quota = await tx.get(quotaRef);
      tx.set(doc, data);
      tx.set(
        quotaRef,
        quotaUpdate(
          old: quota.data(),
          today: utcDay(DateTime.now()),
          scanId: doc.id,
        ),
      );
    });
  }

  @override
  Future<void> pick({
    required String uid,
    required Dog? dog,
    required PickRound round,
    required ConfirmationTicket ticket,
    bool trainingOk = false,
  }) {
    final doc = _col.doc(ticket.scanId);
    final data = pickCreate(
      uid: uid,
      dog: dog,
      round: round,
      ticket: ticket,
      trainingOk: trainingOk,
      createdAt: FieldValue.serverTimestamp(),
    );
    return settlePick(
      data: data,
      write: () =>
          dog == null ? doc.set(data) : _createPending(doc, data, uid),
      readStored: () async =>
          (await doc.get(const GetOptions(source: Source.server))).data(),
    );
  }

  @override
  Future<void> linkNewDog({required String scanId, required String dogId}) =>
      _col.doc(scanId).update({'newDogId': dogId});

  @override
  Future<List<PickRecord>> myPicks(String uid) async {
    final snap = await _col
        .where('confirmerUid', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .limit(kTallyPicks)
        .get();
    return [
      for (final doc in snap.docs) ?PickRecord.fromMap(doc.data()),
    ];
  }

  @override
  Stream<List<ScanConfirmation>> watchToReview() => _col
      .where('status', isEqualTo: 'pending')
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((s) => s.docs.map(ScanConfirmation.fromDoc).toList());

  @override
  Stream<List<ScanConfirmation>> watchLearned({
    required String dogId,
    required String uid,
  }) =>
      learnedQuery(_db, dogId: dogId, uid: uid)
          .snapshots()
          .map((s) => s.docs
              .map(ScanConfirmation.fromDoc)
              // Photos kept from before the opt-in stay listed, so their
              // owner can still remove them.
              .where((c) => c.mayTeach || c.crop != null)
              .toList());

  @override
  Future<void> review({
    required ScanConfirmation item,
    required String uid,
    required bool approve,
  }) =>
      _col.doc(item.id).update(reviewUpdate(
        item: item,
        uid: uid,
        approve: approve,
        reviewedAt: FieldValue.serverTimestamp(),
        deleted: FieldValue.delete(),
      ));

  @override
  Future<void> remove(String id) => _col.doc(id).delete();

  @override
  Future<bool> isAdmin() => _admin();
}

/// Reads the signed-in person's ID token claims, null when signed out.
/// [refresh] fetches a new token instead of the cached one.
typedef ClaimsReader = Future<Map<String, dynamic>?> Function({
  required bool refresh,
});

Future<Map<String, dynamic>?> firebaseClaims({required bool refresh}) async =>
    (await FirebaseAuth.instance.currentUser?.getIdTokenResult(refresh))
        ?.claims;

/// Whether the person has the `admin == true` claim. The claim can be set
/// after they signed in, and a cached token keeps the old claims for up to an
/// hour, so the first check of each app session refreshes the token. Later
/// checks use the cache. A failed refresh (offline) falls back to the cache
/// and is tried again next time.
class AdminCheck {
  AdminCheck(this._claims);

  final ClaimsReader _claims;
  bool _refreshed = false;

  Future<bool> call() async {
    Map<String, dynamic>? claims;
    if (_refreshed) {
      claims = await _claims(refresh: false);
    } else {
      try {
        claims = await _claims(refresh: true);
        // Signed out: nothing was refreshed, so try again after sign-in.
        if (claims != null) _refreshed = true;
      } on Object {
        claims = await _claims(refresh: false);
      }
    }
    return claims?['admin'] == true;
  }
}

/// Learned photos of [dogId] that [uid] confirmed themselves: the only ones an
/// owner may read or delete (ADR-0037). Index: dogId, confirmerUid, answer,
/// status.
Query<Map<String, dynamic>> learnedQuery(
  FirebaseFirestore db, {
  required String dogId,
  required String uid,
}) =>
    db
        .collection('scanConfirmations')
        .where('dogId', isEqualTo: dogId)
        .where('confirmerUid', isEqualTo: uid)
        .where('answer', isEqualTo: 'yes')
        .where('status', isEqualTo: 'approved');

/// The write that settles [item]. A photo that will not teach Snoutbook has
/// served its purpose, so its crop goes with it: on a rejection, and on
/// approving an answer without the opt-in (ADR-0040; the rules insist).
Map<String, Object?> reviewUpdate({
  required ScanConfirmation item,
  required String uid,
  required bool approve,
  required Object reviewedAt,
  required Object deleted,
}) =>
    {
      'status': approve ? 'approved' : 'rejected',
      'reviewedBy': uid,
      'reviewedAt': reviewedAt,
      if (!approve || !item.mayTeach) 'crop': deleted,
    };

/// The create a confirmation writes. `scan` must equal the service's receipt,
/// so every value is the response's own (ADR-0036 §3).
Map<String, Object?> confirmationCreate({
  required String uid,
  required Dog dog,
  required bool yes,
  required ConfirmationTicket ticket,
  required int rank,
  required double score,
  double? breedAgreement,
  required Object createdAt,
}) {
  final owner = dog.registeredBy == uid;
  return {
    'dogId': dog.id,
    'confirmerUid': uid,
    'ownerUid': dog.registeredBy,
    'answer': yes ? 'yes' : 'no',
    'status': !yes || owner ? 'approved' : 'pending',
    if (yes) 'crop': Blob(ticket.crop),
    'scan': {
      'scanId': ticket.scanId,
      'score': score,
      'rank': rank,
      'breedAgreement': breedAgreement,
      'breedTop3': ticket.breedTop3,
      'pipelineVersion': ticket.pipelineVersion,
    },
    'createdAt': createdAt,
  };
}

/// The create a pick writes (ADR-0038). Like [confirmationCreate], `scan` is
/// the receipt's own values: the candidate row's if the dog has one, else the
/// area's, and nothing for "none". Counts only: no id of a dog that was merely
/// shown is stored.
Map<String, Object?> pickCreate({
  required String uid,
  required Dog? dog,
  required PickRound round,
  required ConfirmationTicket ticket,
  required Object createdAt,
  bool trainingOk = false,
}) {
  final offer = round.offer;
  final row = dog == null ? null : offer.rowOf(dog.id);
  final area = dog == null ? null : offer.area[dog.id];
  // A "top" the app can't name both halves of is no guess at all.
  final top = offer.topScore == null ? null : offer.topDogId;
  return {
    'confirmerUid': uid,
    if (dog != null) ...{
      'dogId': dog.id,
      'ownerUid': dog.registeredBy,
      'crop': Blob(ticket.crop),
      // True or absent: "none" keeps no photo to teach with.
      if (trainingOk) 'trainingOk': true,
    },
    'answer': dog == null ? 'none' : 'yes',
    'status': dog == null ? 'approved' : 'pending',
    'scan': {
      'scanId': ticket.scanId,
      'score': row != null ? row.score : area?.score,
      'rank': row?.rank,
      'breedAgreement': row != null ? row.breedAgreement : area?.breedAgreement,
      'breedTop3': ticket.breedTop3,
      'pipelineVersion': ticket.pipelineVersion,
    },
    'pick': {
      'shownCount': round.options.length,
      if (dog != null) ...{
        'pickedIndex': round.options.indexWhere((d) => d.id == dog.id),
        'topShown': top != null && round.options.any((d) => d.id == top),
      },
      'topDogId': top,
      'topScore': top == null ? null : offer.topScore,
      // Area picks (round 7) ran no model: null, as the receipt says.
      'modelId': offer.modelId.isEmpty ? null : offer.modelId,
      'appVersion': kAppVersion,
    },
    'createdAt': createdAt,
  };
}

/// Runs the [write] of a pick. A create whose reply got lost is refused when it
/// is tried again, because the document is there: then what [readStored] finds
/// decides. The same pick counts as saved; another one is [AlreadyPicked].
Future<void> settlePick({
  required Map<String, Object?> data,
  required Future<void> Function() write,
  required Future<Map<String, dynamic>?> Function() readStored,
}) async {
  try {
    await write();
  } on Object catch (e) {
    final refused =
        e is FirebaseException && e.code == 'permission-denied';
    if (!refused && e is! QuotaUsedUp) rethrow;
    Map<String, dynamic>? stored;
    try {
      stored = await readStored();
    } on Object {
      // Nothing there (the rules refuse that read too), or no connection.
    }
    if (stored == null) rethrow;
    final taught = parseTrainingOk(stored);
    final same = stored['answer'] == data['answer'] &&
        stored['dogId'] == data['dogId'];
    if (!same || taught != (data['trainingOk'] == true)) {
      throw AlreadyPicked(
          dogId: stored['dogId'] as String?, trainingOk: taught);
    }
  }
}

/// This scan is already saved, not as it was just picked: with [dogId] (null
/// for "none of these") and the teaching choice as [trainingOk].
class AlreadyPicked implements Exception {
  const AlreadyPicked({required this.dogId, required this.trainingOk});

  final String? dogId;
  final bool trainingOk;
}

/// How many of a person's latest picks the tally looks at.
const kTallyPicks = 200;

/// One of a person's own picks, as far as the tally needs it.
class PickRecord {
  const PickRecord({this.dogId, this.topDogId, this.at});

  /// When it was made; null while the server time isn't back yet.
  final DateTime? at;

  /// Null for "none of these".
  final String? dogId;

  /// Snoutbook's guess, or null when it had none.
  final String? topDogId;

  /// Null for a confirmation from before picks.
  static PickRecord? fromMap(Map<String, dynamic> data) {
    final pick = data['pick'];
    if (pick is! Map) return null;
    final at = data['createdAt'];
    return PickRecord(
      dogId: data['dogId'] as String?,
      topDogId: pick['topDogId'] as String?,
      at: dateOf(at),
    );
  }
}

/// You against Snoutbook. Only picks where both named a dog count: a "none of
/// these" never breaks a streak, so nobody is nudged into naming a wrong dog.
class PickTally {
  const PickTally({this.same = 0, this.total = 0, this.streak = 0});

  /// [picks] newest first.
  factory PickTally.of(Iterable<PickRecord> picks) {
    var same = 0, total = 0, streak = 0;
    for (final p in picks) {
      if (p.dogId == null || p.topDogId == null) continue;
      if (p.dogId == p.topDogId) {
        if (streak == total) streak++;
        same++;
      }
      total++;
    }
    return PickTally(same: same, total: total, streak: streak);
  }

  final int same;
  final int total;

  /// The latest picks in a row where both named the same dog.
  final int streak;
}

/// Your picks, counted by people alone (round 7): how many dogs you have
/// named, and on how many days in a row up to today (or yesterday, so the
/// streak lives until the day is over) you named one. "None of these" is
/// never counted against you, and nothing compares you with the AI.
class PickStreak {
  const PickStreak({this.picks = 0, this.days = 0, this.more = false});

  /// [picks] newest first, at most [kTallyPicks]; [now] for "today".
  factory PickStreak.of(Iterable<PickRecord> picks, DateTime now,
      {bool more = false}) {
    var count = 0;
    final days = <int>{};
    for (final p in picks) {
      if (p.dogId == null) continue;
      count++;
      days.add(indiaDay(p.at ?? now));
    }
    final today = indiaDay(now);
    var day = days.contains(today) ? today : today - 1;
    var streak = 0;
    while (days.contains(day)) {
      streak++;
      day--;
    }
    return PickStreak(picks: count, days: streak, more: more);
  }

  final int picks;
  final int days;

  /// [picks] stopped at the read's limit: there are more.
  final bool more;
}

/// Days since the epoch in India time, the day the board's counts use.
int indiaDay(DateTime t) =>
    t.toUtc().add(const Duration(hours: 5, minutes: 30)).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

/// Days since the epoch, UTC: the `confirmQuota.day` the rules compute.
int utcDay(DateTime now) =>
    now.toUtc().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

/// The next `confirmQuota/{uid}`: count 1 on a new day, else one more.
/// Throws [QuotaUsedUp] rather than writing a 21st.
Map<String, Object?> quotaUpdate({
  required Map<String, dynamic>? old,
  required int today,
  required String scanId,
}) {
  final sameDay = old != null && old['day'] == today;
  final count = sameDay ? ((old['count'] as num?)?.toInt() ?? 0) + 1 : 1;
  if (count > kPendingPerDay) throw const QuotaUsedUp();
  return {'day': today, 'count': count, 'last': scanId};
}

class QuotaUsedUp implements Exception {
  const QuotaUsedUp();
}

final confirmationRepositoryProvider = Provider<ConfirmationRepository>(
  (ref) => kSupabase
      ? SupabaseConfirmationRepository(ref.watch(supabaseClientProvider))
      : FirestoreConfirmationRepository(
    ref.watch(firestoreProvider),
    firebaseClaims,
  ),
);
