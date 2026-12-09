import 'package:cloud_firestore/cloud_firestore.dart';

import '../stored_time.dart';
export '../stored_time.dart' show dateOf;

import '../../core/images/key_frame.dart';
import '../../core/location/place_trust.dart';
import '../map/map_pin.dart' show DogKind;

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

/// How a dog's place was set: the dog document's `homeSource`
/// (data-model.md § dogs). A dog without one was placed where the phone was,
/// before round 3, and is what the one-time fix-up looks for.
abstract final class HomeSource {
  /// Looked up from the area and city.
  static const area = 'area';

  /// A pin dropped (or moved) on the map by hand.
  static const pin = 'pin';

  /// "I'm with the dog now": the phone's own position, by the person's choice.
  static const here = 'here';

  /// The owner looked at an old place and said it is right.
  static const checked = 'checked';

  static const all = [area, pin, here, checked];
}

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
    this.city,
    this.approxGeohash,
    this.homeSource,
    this.placeSource,
    this.placeEvidence,
    this.kind,
    this.notes,
    this.photoBase64,
    this.primaryPhotoId,
    this.keyFrame,
    this.createdAt,
    this.breedLabel,
    this.breedEstimate,
    this.archivedAt,
  });

  final String id;
  final String name;
  final String status; // active | archived
  final String sex; // male | female | unknown
  final String ageBand; // puppy | adult | senior | unknown
  final String earNotch; // yes | no | unsure (ABC sterilization marker)
  final String collar; // yes | no | unsure
  final List<String> temperamentTags; // subset of kTemperamentVocab
  /// captured | skipped | null. Read-only now: the app stopped collecting nose
  /// prints (ADR-0022), so new dogs leave it unset.
  final String? nosePrintStatus;
  final String? areaLabel;

  /// The town or city [areaLabel] is in (round 3). Null for older dogs.
  final String? city;

  /// How the home place was set: `area`, `pin`, `here` or `checked` (the
  /// owner confirmed an older place). Null means the place predates round 3
  /// and may be wherever the phone was at registration; the app offers to
  /// fix those once (`HomeFixup`).
  final String? homeSource;

  /// Where the place came from (round 8, ADR-0047): the dog document's
  /// `placeSource`. Null for a dog saved before round 8; [placeTrust] then
  /// reads [homeSource].
  final PlaceSource? placeSource;

  /// A place that lost a conflict, or the open side of one: its source and
  /// ~4.9 km cell (`placeEvidence`). Null when nothing ever disagreed.
  final PlaceEvidence? placeEvidence;

  /// How far this dog's place can be trusted, for every dog: its own
  /// [placeSource], or the nearest one for an older dog. Null when the dog
  /// has no place at all.
  PlaceSource? get placeTrust =>
      placeSource ??
      PlaceSource.ofLegacy(homeSource, hasPlace: approxGeohash != null);

  /// `approxLocation.geohash` — the dog's coarse home area (precision 5, ~4.9 km),
  /// captured at registration when the device allowed it. Null for every dog
  /// registered before the location capability existed, and for anyone who
  /// declined. The AI service reads this field itself; the app carries it so a
  /// profile can say where a dog is usually found without a second read.
  final String? approxGeohash;

  /// Street dog or pet (ADR-0023). Null for dogs registered before the map,
  /// until their registrant says which; such a dog can't go on the map.
  final DogKind? kind;
  final String? notes;
  final String? photoBase64;

  /// The photo doc shown as the dog's key photo; null for dogs registered
  /// before it was chosen (their first photo is the key photo).
  final String? primaryPhotoId;

  /// How the key photo is framed (`keyPhotoCrop`); null means the centre.
  final KeyFrame? keyFrame;

  /// Empty when the registrant's account was deleted — render "a neighbor".
  final String registeredBy;
  final DateTime? createdAt;

  /// The breed the registrant confirmed at registration (F-009) — a slug from
  /// `kBreedDisplayNames`, or null for dogs registered before the field, or
  /// where nobody chose one.
  final String? breedLabel;

  /// The AI service's own estimate, written server-side from the first indexed
  /// photo. Read-only to the app — rules forbid clients writing it at all.
  final BreedEstimate? breedEstimate;

  /// The breed to speak about this dog with, and how much to hedge it.
  ///
  /// The registrant's own answer wins whenever there is one: they were standing
  /// in front of the dog, and a classifier that has never been trained on a
  /// Pariah dog was not. Falling back to the estimate keeps the knowledge card
  /// working for dogs nobody labelled, which is most of the ones scanned by
  /// someone other than their registrant.
  ///
  /// Null only when there is neither — the card then shows nothing rather than
  /// guessing, and the `mixed` fallback is the *renderer's* decision, not a
  /// claim stored on the dog.
  ({String label, bool confirmed})? get breed {
    if (breedLabel != null && breedLabel!.isNotEmpty) {
      return (label: breedLabel!, confirmed: true);
    }
    final top = breedEstimate?.top;
    if (top != null && top.isNotEmpty) {
      return (label: top.first.label, confirmed: false);
    }
    return null;
  }

  bool get isArchived => status == 'archived';

  /// When the owner archived the dog (ADR-0030). It stays archived until they
  /// restore or delete it. Null for active dogs and for dogs archived before
  /// the stamp existed.
  final DateTime? archivedAt;

  /// The one temperament tag with safety semantics (S-08 caution banner).
  bool get hasAvoidTag => temperamentTags.contains('avoid');

  factory Dog.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) =>
      Dog.fromMap(doc.id, doc.data() ?? const {});

  /// [data] in the Firestore document's shape (camelCase keys); the Supabase
  /// build maps its rows onto the same keys.
  factory Dog.fromMap(String id, Map<String, dynamic> data) {
    return Dog(
      id: id,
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
      city: data['city'] as String?,
      homeSource: data['homeSource'] as String?,
      placeSource: PlaceSource.parse(data['placeSource']),
      placeEvidence: PlaceEvidence.fromMap(data['placeEvidence']),
      approxGeohash:
          (data['approxLocation'] as Map<String, dynamic>?)?['geohash'] as String?,
      kind: DogKind.parse(data['kind']),
      notes: data['notes'] as String?,
      photoBase64: data['photoBase64'] as String?,
      primaryPhotoId: data['primaryPhotoId'] as String?,
      keyFrame: KeyFrame.fromCrop(data['keyPhotoCrop']),
      registeredBy: (data['registeredBy'] as String?) ?? '',
      createdAt: dateOf(data['createdAt']),
      breedLabel: data['breedLabel'] as String?,
      breedEstimate:
          BreedEstimate.fromMap(data['breedEstimate'] as Map<String, dynamic>?),
      archivedAt: dateOf(data['archivedAt']),
    );
  }
}

/// One ranked breed guess from the AI service's estimate.
class BreedGuess {
  const BreedGuess({required this.label, required this.confidence});

  final String label;
  final double confidence;
}

/// The `breedEstimate` block the AI service writes onto a dog document
/// (api-spec.md § breed). Server-owned: the app reads it and never writes it.
class BreedEstimate {
  const BreedEstimate({
    required this.top,
    required this.indieOrMix,
    required this.modelId,
  });

  /// Ranked best-first, at most three (F-009's top-k).
  final List<BreedGuess> top;

  /// The classifier's own admission that this dog doesn't sit cleanly in any
  /// one class it knows — which, for an Indie, is the correct answer rather
  /// than a failure (docs/03-ai/breed-classification.md § the Indie problem).
  final bool indieOrMix;
  final String modelId;

  /// Tolerant by construction: this is server-written data read by a client
  /// that may be older than the writer, so a shape it doesn't recognise
  /// degrades to null rather than throwing inside a Firestore snapshot mapper.
  static BreedEstimate? fromMap(Map<String, dynamic>? data) {
    if (data == null) return null;
    final rawTop = data['top'];
    if (rawTop is! List) return null;
    final guesses = <BreedGuess>[];
    for (final raw in rawTop) {
      if (raw is! Map) continue;
      final label = raw['label'];
      if (label is! String) continue;
      guesses.add(BreedGuess(
        label: label,
        confidence: (raw['confidence'] as num?)?.toDouble() ?? 0,
      ));
    }
    if (guesses.isEmpty) return null;
    return BreedEstimate(
      top: guesses,
      indieOrMix: data['indieOrMix'] as bool? ?? false,
      modelId: (data['modelId'] as String?) ?? '',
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
    this.frame,
  });

  final String id;
  final String type; // body | face | nose

  /// How this photo is framed (`crop`, round 5); null until someone frames it.
  final KeyFrame? frame;
  final String uploadedBy;
  final String? inlineData; // base64 JPEG (normalized by F-004's pipeline)
  final String? storagePath;
  final DateTime? createdAt;

  factory DogPhotoDoc.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) =>
      DogPhotoDoc.fromMap(doc.id, doc.data() ?? const {});

  factory DogPhotoDoc.fromMap(String id, Map<String, dynamic> data) {
    return DogPhotoDoc(
      id: id,
      type: (data['type'] as String?) ?? 'body',
      uploadedBy: (data['uploadedBy'] as String?) ?? '',
      inlineData: data['inlineData'] as String?,
      storagePath: data['storagePath'] as String?,
      createdAt: dateOf(data['createdAt']),
      frame: KeyFrame.fromCrop(data['crop']),
    );
  }
}

