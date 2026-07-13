/// A signed-in user as the app's domain sees it — never a Firebase `User`
/// (Data layer returns domain types, per frontend.md).
///
/// Minimal for the M0 skeleton (F001-T3); richer profile fields arrive with
/// F-002, and freezed models land with the real domain types (Coding Standards).
class AppUser {
  const AppUser({required this.uid});

  final String uid;
}
