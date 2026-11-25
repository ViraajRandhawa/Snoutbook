import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dogs/dog.dart';
import '../dogs/dog_repository.dart' show firestoreProvider;
import '../scan/scan_result.dart';

/// "Is this Fofo? Yes / No" after a scan, stored as `scanConfirmations/{scanId}`
/// (ADR-0036 §3). An owner's "yes" counts at once; anyone else's waits for the
/// reviewer. A "no" keeps no picture and is never reviewed.
///
/// `confirmerUid` is readable by the owner (rules can't hide one field), so this
/// type does not carry it: who confirmed must never reach the UI (ADR-0036 §6).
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

/// `config/confirmations.reviewer` (ADR-0036 §3). Missing means [admin].
enum ReviewerSetting {
  admin,
  owner,
  both;

  static ReviewerSetting parse(Object? raw) => switch (raw) {
        'owner' => owner,
        'both' => both,
        _ => admin,
      };

  bool get ownerReviews => this != admin;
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

  /// Pending "yes" confirmations, newest first: every one for the admin,
  /// otherwise those on [uid]'s dogs.
  Stream<List<ScanConfirmation>> watchToReview({
    required String uid,
    required bool admin,
  });

  /// Approved "yes" photos of [dogId], for its owner [uid].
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

  Stream<ReviewerSetting> watchReviewerSetting();

  /// Whether the signed-in person has the `admin == true` claim.
  Future<bool> isAdmin();
}

class FirestoreConfirmationRepository implements ConfirmationRepository {
  FirestoreConfirmationRepository(this._db, this._auth);

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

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
  Stream<List<ScanConfirmation>> watchToReview({
    required String uid,
    required bool admin,
  }) {
    Query<Map<String, dynamic>> q = _col.where('status', isEqualTo: 'pending');
    if (!admin) {
      q = q
          .where('ownerUid', isEqualTo: uid)
          .where('answer', isEqualTo: 'yes');
    }
    return q
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((s) => s.docs.map(ScanConfirmation.fromDoc).toList());
  }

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
  Stream<ReviewerSetting> watchReviewerSetting() => _db
      .collection('config')
      .doc('confirmations')
      .snapshots()
      .map((s) => ReviewerSetting.parse(s.data()?['reviewer']));

  @override
  Future<bool> isAdmin() async {
    final token = await _auth.currentUser?.getIdTokenResult();
    return token?.claims?['admin'] == true;
  }
}

/// Learned photos of [dogId] as its owner [uid] may read them (ADR-0036 §3).
/// Account deletion uses it too, so the index is the same one.
Query<Map<String, dynamic>> learnedQuery(
  FirebaseFirestore db, {
  required String dogId,
  required String uid,
}) =>
    db
        .collection('scanConfirmations')
        .where('dogId', isEqualTo: dogId)
        .where('ownerUid', isEqualTo: uid)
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
    FirebaseAuth.instance,
  ),
);

final reviewerSettingProvider = StreamProvider<ReviewerSetting>(
  (ref) => ref.watch(confirmationRepositoryProvider).watchReviewerSetting(),
);
