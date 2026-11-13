/// A signed-in user as the app's domain sees it — never a Firebase `User`
/// (Data layer returns domain types, per frontend.md).
///
/// Minimal for the M0 skeleton (F001-T3); richer profile fields arrive with
/// F-002, and freezed models land with the real domain types (Coding Standards).
class AppUser {
  const AppUser({required this.uid, required this.displayName});

  final String uid;

  /// How this person is named to other people. For anonymous sign-in there is
  /// no real name to show, so we derive a stable pseudonym from the uid —
  /// see [pseudonymFor]. Added by F-015 for chat; comments (F-016) now need
  /// it to attribute posts to *someone*, and ADR-0012 caps human exposure at a
  /// display name.
  final String displayName;
}

// Deterministic pseudonym parts. Forgettable on purpose: a comment name should
// identify a voice across comments without inviting a persona.
const _adjectives = <String>[
  'Sunny', 'Cosy', 'Kind', 'Happy', 'Gentle', 'Brave', 'Merry', 'Snug',
  'Warm', 'Cheery', 'Quiet', 'Sleepy', 'Lucky', 'Breezy', 'Toasty', 'Jolly',
];

const _nouns = <String>[
  'Neighbour', 'Friend', 'Pal', 'Buddy', 'Walker', 'Sidekick', 'Human',
  'Companion', 'Wanderer', 'Regular', 'Visitor', 'Local',
];

/// A stable, friendly pseudonym derived from [uid] — e.g. "Sunny Neighbour".
///
/// Deterministic so the same person reads as the same voice across comments
/// and across sessions, and pseudonymous so [ADR-0012]'s "humans stay minimally
/// visible" survives contact with a comment surface. Collisions are possible and
/// harmless: this is a display name, never an identifier — `authorId` is.
String pseudonymFor(String uid) {
  // FNV-1a: tiny, stable, and dependency-free (dependency policy rule 1 —
  // a hash this small gets written, not installed).
  var hash = 0x811c9dc5;
  for (final unit in uid.codeUnits) {
    hash = (hash ^ unit) * 0x01000193 & 0xFFFFFFFF;
  }
  final adjective = _adjectives[hash % _adjectives.length];
  final noun = _nouns[(hash ~/ _adjectives.length) % _nouns.length];
  return '$adjective $noun';
}
