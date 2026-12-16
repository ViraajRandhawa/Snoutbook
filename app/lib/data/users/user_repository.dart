import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/app_user.dart';
import '../dogs/dog_repository.dart' show firestoreProvider;
import '../../core/env/backend.dart';
import '../supabase/client.dart';
import '../supabase/supabase_user_repository.dart';

/// The `users/{uid}` document lifecycle (F002-T2, data-model.md § users).
/// Deliberately tiny: the doc carries only the public-facing display name —
/// email and provider identities live in Firebase Auth and are never mirrored
/// into Firestore (and `firestore.rules` rejects extra fields).
abstract class UserRepository {
  /// Creates `users/{uid}` on first sign-in; repairs it if missing. Idempotent
  /// and cheap (one read; a write only when absent), so callers run it on
  /// every session start.
  Future<void> ensureProfile(AppUser user);

  /// The display name behind "Registered by …" attribution, or null when the
  /// profile doc doesn't exist (or the reader isn't signed in — `users` reads
  /// require auth, unlike the dog itself). Throws when it can't be read
  /// (offline), so that is never taken for "no name".
  Future<String?> displayNameOf(String uid);

  /// Renames the profile (S-11). Attribution reads this doc, so the new name
  /// shows up on every dog they registered (F014-AC4). Throws
  /// [ReservedNameException] for a name that poses as the app or its team.
  Future<void> updateDisplayName(String uid, String displayName);
}

/// The server refused a name like "Snoutbook Team" or "Admin"
/// (`display_name_reserved()`, sb39): the person picks another.
class ReservedNameException implements Exception {
  const ReservedNameException();

  /// What to tell them.
  static const message = "That name can't be used. Pick another.";
}

class FirestoreUserRepository implements UserRepository {
  FirestoreUserRepository(this._db);

  final FirebaseFirestore _db;

  @override
  Future<void> ensureProfile(AppUser user) async {
    final ref = _db.collection('users').doc(user.uid);
    if ((await ref.get()).exists) return;
    await ref.set({
      'displayName': user.displayName,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {
    // `update`, not `set` — firestore.rules requires `createdAt` to survive an
    // update byte-identical, and a `set` would drop it.
    await _db.collection('users').doc(uid).update({'displayName': displayName});
  }

  @override
  Future<String?> displayNameOf(String uid) async {
    try {
      final doc = await _db.collection('users').doc(uid).get();
      return doc.data()?['displayName'] as String?;
    } catch (_) {
      // Signed-out readers are rules-denied here; attribution falls back.
      return null;
    }
  }
}

/// Real repo by default (same pattern as `dogRepositoryProvider`); tests
/// override with a fake so no widget test touches Firestore.
final userRepositoryProvider = Provider<UserRepository>(
  (ref) => kSupabase
      ? SupabaseUserRepository(ref.watch(supabaseClientProvider))
      : FirestoreUserRepository(ref.watch(firestoreProvider)),
);
