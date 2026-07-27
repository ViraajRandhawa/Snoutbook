import 'package:cloud_firestore/cloud_firestore.dart';

/// The controlled temperament vocabulary (data-model.md). Vocab changes are
/// decisions, not edits — `firestore.rules` enforces membership.
const kTemperamentVocab = <String>[
  'friendly',
  'shy',
  'playful',
  'food-loving',
  'keeps-distance',
  'avoid',
];

/// A dog's public identity — the M1 subset of the `dogs/{dogId}` schema in
/// data-model.md (breed estimate and embeddings arrive with the AI milestones).
/// Domain type: repositories return this, never a raw `DocumentSnapshot`
/// (frontend.md layering).
///
/// TODO(TD-BETA-PHOTO): [photoBase64] is the inline hero image — the real
/// schema stores photos in Cloud Storage. Inline base64 keeps M1 on Firestore's
/// free tier (Storage buckets now require billing); photo docs carry
/// `inlineData` the same way. Migrate when Storage is provisioned.
class Dog {
  const Dog({
    required this.id,
    required this.name,
    required this.status,
    required this.sex,
    required this.ageBand,
    required this.earNotch,
    required this.collar,
    required this.temperamentTags,
    required this.registeredBy,
    this.nosePrintStatus,
    this.areaLabel,
    this.approxGeohash,
    this.notes,
    this.photoBase64,
    this.createdAt,
  });

  final String id;
  final String name;
  final String status; // active | archived
  final String sex; // male | female | unknown
  final String ageBand; // puppy | adult | senior | unknown
  final String earNotch; // yes | no | unsure (ABC sterilization marker)
  final String collar; // yes | no | unsure
  final List<String> temperamentTags; // subset of kTemperamentVocab
  final String? nosePrintStatus; // captured | skipped | null (pre-M1 dogs)
  final String? areaLabel;

  /// `approxLocation.geohash` — the dog's coarse home area (precision 5, ~4.9 km),
  /// captured at registration when the device allowed it. Null for every dog
  /// registered before the location capability existed, and for anyone who
  /// declined. The AI service reads this field itself; the app carries it so a
  /// profile can say where a dog is usually found without a second read.
  final String? approxGeohash;
  final String? notes;
  final String? photoBase64;

  /// Empty when the registrant's account was deleted — render "a neighbor".
  final String registeredBy;
  final DateTime? createdAt;

  bool get isArchived => status == 'archived';

  /// The one temperament tag with safety semantics (S-08 caution banner).
  bool get hasAvoidTag => temperamentTags.contains('avoid');

  factory Dog.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? const {};
    return Dog(
      id: doc.id,
      name: (data['name'] as String?) ?? 'Unnamed',
      status: (data['status'] as String?) ?? 'active',
      sex: (data['sex'] as String?) ?? 'unknown',
      ageBand: (data['ageBand'] as String?) ?? 'unknown',
      earNotch: (data['earNotch'] as String?) ?? 'unsure',
      collar: (data['collar'] as String?) ?? 'unsure',
      temperamentTags: List<String>.from(
          (data['temperamentTags'] as List?) ?? const <String>[]),
      nosePrintStatus: data['nosePrintStatus'] as String?,
      areaLabel: data['areaLabel'] as String?,
      approxGeohash:
          (data['approxLocation'] as Map<String, dynamic>?)?['geohash'] as String?,
      notes: data['notes'] as String?,
      photoBase64: data['photoBase64'] as String?,
      registeredBy: (data['registeredBy'] as String?) ?? '',
      createdAt: (data['createdAt'] as Timestamp?)?.toDate(),
    );
  }
}

/// One `dogs/{dogId}/photos/{photoId}` document (data-model.md). Carries either
/// [inlineData] (TD-BETA-PHOTO, today) or [storagePath] (once Storage exists) —
/// exactly one, enforced by rules.
class DogPhotoDoc {
  const DogPhotoDoc({
    required this.id,
    required this.type,
    required this.uploadedBy,
    this.inlineData,
    this.storagePath,
    this.createdAt,
  });

  final String id;
  final String type; // body | face | nose
  final String uploadedBy;
  final String? inlineData; // base64 JPEG (normalized by F-004's pipeline)
  final String? storagePath;
  final DateTime? createdAt;

  factory DogPhotoDoc.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? const {};
    return DogPhotoDoc(
      id: doc.id,
      type: (data['type'] as String?) ?? 'body',
      uploadedBy: (data['uploadedBy'] as String?) ?? '',
      inlineData: data['inlineData'] as String?,
      storagePath: data['storagePath'] as String?,
      createdAt: (data['createdAt'] as Timestamp?)?.toDate(),
    );
  }
}
