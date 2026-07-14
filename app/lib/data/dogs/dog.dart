import 'package:cloud_firestore/cloud_firestore.dart';

/// A dog's public identity — the beta subset of the `dogs/{dogId}` schema in
/// data-model.md (temperament tags, breed estimate, and the photos subcollection
/// arrive with the AI milestones). Domain type: repositories return this, never a
/// raw `DocumentSnapshot` (frontend.md layering).
///
/// TODO(TD-BETA-PHOTO): [photoBase64] is a beta shortcut — the real schema stores
/// photos in Cloud Storage under `dogs/{dogId}/photos/…` with an embedding. Inline
/// base64 keeps the demo on Firestore's free tier (kept < 1 MiB/doc by capturing
/// downscaled images). Migrate to Storage when the AI pipeline lands.
class Dog {
  const Dog({
    required this.id,
    required this.name,
    required this.sex,
    required this.ageBand,
    required this.earNotch,
    required this.registeredBy,
    this.areaLabel,
    this.notes,
    this.photoBase64,
    this.createdAt,
  });

  final String id;
  final String name;
  final String sex; // male | female | unknown
  final String ageBand; // puppy | adult | senior | unknown
  final String earNotch; // yes | no | unsure (ABC sterilization marker)
  final String? areaLabel;
  final String? notes;
  final String? photoBase64;
  final String registeredBy;
  final DateTime? createdAt;

  factory Dog.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? const {};
    return Dog(
      id: doc.id,
      name: (data['name'] as String?) ?? 'Unnamed',
      sex: (data['sex'] as String?) ?? 'unknown',
      ageBand: (data['ageBand'] as String?) ?? 'unknown',
      earNotch: (data['earNotch'] as String?) ?? 'unsure',
      areaLabel: data['areaLabel'] as String?,
      notes: data['notes'] as String?,
      photoBase64: data['photoBase64'] as String?,
      registeredBy: (data['registeredBy'] as String?) ?? '',
      createdAt: (data['createdAt'] as Timestamp?)?.toDate(),
    );
  }
}
