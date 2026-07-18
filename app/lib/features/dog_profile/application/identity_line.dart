import '../../../data/dogs/dog.dart';

/// Composes S-08's one-line identity summary — e.g. "Female · Adult ·
/// Ear-notched ✂️ · Collared". Graceful with missing/unknown fields: an
/// 'unknown' never renders as the word "unknown" on a profile (F006-T2).
///
/// Breed joins the line when M2 starts writing `breedEstimate`; until then the
/// line is built from what a human recorded.
String identityLine(Dog dog) {
  final parts = <String>[
    if (dog.sex != 'unknown') _cap(dog.sex),
    if (dog.ageBand != 'unknown') _cap(dog.ageBand),
    if (dog.earNotch == 'yes') 'Ear-notched ✂️',
    if (dog.collar == 'yes') 'Collared',
  ];
  return parts.join(' · ');
}

String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
