import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dogs/dog.dart';
import '../dogs/dog_repository.dart' show firestoreProvider;
import '../scan/scan_result.dart';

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
  });

  final String id;
  final String dogId;
  final ConfirmationStatus status;
  final Uint8List? crop;
  final double? score;
  final double? breedAgreement;
  final DateTime? createdAt;

  static ScanConfirmation fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? const <String, dynamic>{};
    final scan = data['scan'] is Map
        ? data['scan'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final crop = data['crop'];
    final created = data['createdAt'];
    return ScanConfirmation(
      id: doc.id,
      dogId: data['dogId'] as String? ?? '',
      status: ConfirmationStatus.parse(data['status']),
      crop: crop is Blob ? crop.bytes : null,
      score: (scan['score'] as num?)?.toDouble(),
      breedAgreement: (scan['breedAgreement'] as num?)?.toDouble(),
      createdAt: created is Timestamp ? created.toDate() : null,
    );
  }
}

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

  /// Every pending "yes" confirmation, newest first. Admin only.
  Stream<List<ScanConfirmation>> watchToReview();

  /// Approved "yes" photos of [dogId] that its owner [uid] confirmed.
  Stream<List<ScanConfirmation>> watchLearned({
    required String dogId,
    required String uid,
  });

  /// Approves or rejects a pending confirmation. A rejection drops the crop.
  Future<void> review({
    required String id,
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
    // Someone else's dog: the pending create and the day's quota go together,
    // and the rules check each against the other (ADR-0036 §3).
    final quotaRef = _db.collection('confirmQuota').doc(uid);
    await _db.runTransaction((tx) async {
      final quota = await tx.get(quotaRef);
      tx.set(doc, data);
      tx.set(
        quotaRef,
        quotaUpdate(
          old: quota.data(),
          today: utcDay(DateTime.now()),
          scanId: ticket.scanId,
        ),
      );
    });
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
          .map((s) => s.docs.map(ScanConfirmation.fromDoc).toList());

  @override
  Future<void> review({
    required String id,
    required String uid,
    required bool approve,
  }) =>
      _col.doc(id).update({
        'status': approve ? 'approved' : 'rejected',
        'reviewedBy': uid,
        'reviewedAt': FieldValue.serverTimestamp(),
        if (!approve) 'crop': FieldValue.delete(),
      });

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
  (ref) => FirestoreConfirmationRepository(
    ref.watch(firestoreProvider),
    firebaseClaims,
  ),
);
