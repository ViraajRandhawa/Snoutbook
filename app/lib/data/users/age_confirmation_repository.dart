import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dogs/dog_repository.dart' show firestoreProvider;
import '../../core/env/backend.dart';
import '../supabase/client.dart';
import '../supabase/supabase_user_repository.dart';
import '../../core/errors/crash_reporter.dart';

/// Whether a person has confirmed they are 18 or older. Snoutbook is for
/// adults only (owner's ruling 2026-11-16; India's DPDP Act treats anyone
/// under 18 as a child whose data needs a parent's verified consent).
///
/// The record is `users/{uid}/private/consent.adultConfirmedAt`, a server
/// time. It sits in a private sub-document because `users/{uid}` itself is
/// readable by every signed-in person (attribution), and when someone
/// confirmed their age is nobody else's business.
abstract class AgeConfirmationRepository {
  Future<bool> hasConfirmed(String uid);
  Future<void> confirm(String uid);
}

class FirestoreAgeConfirmationRepository implements AgeConfirmationRepository {
  FirestoreAgeConfirmationRepository(this._db);

  final FirebaseFirestore _db;

  static String _key(String uid) => 'adult_confirmed_$uid';

  DocumentReference<Map<String, dynamic>> _doc(String uid) =>
      _db.collection('users').doc(uid).collection('private').doc('consent');

  @override
  Future<bool> hasConfirmed(String uid) async {
    // The device remembers a confirmation, so app start doesn't wait for the
    // network every time. A new device asks the server once.
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_key(uid)) ?? false) return true;
    final snap = await _doc(uid).get();
    final confirmed = snap.data()?['adultConfirmedAt'] != null;
    if (confirmed) await prefs.setBool(_key(uid), true);
    return confirmed;
  }

  @override
  Future<void> confirm(String uid) async {
    await (await SharedPreferences.getInstance()).setBool(_key(uid), true);
    // Not awaited: an offline write only completes once the server has it,
    // and the person shouldn't be stuck on this page until then. Firestore
    // keeps the write and sends it when the phone is back online.
    unawaited(_doc(uid)
        .set({'adultConfirmedAt': FieldValue.serverTimestamp()})
        .catchError((Object e) {
      reportFailure('consent write failed', e); // no user id in logs (L3)
    }));
  }
}

/// For the live integration tests: their test accounts are adults already,
/// and the gate would otherwise stop every run at "One thing first".
@visibleForTesting
class PreconfirmedAgeConfirmationRepository implements AgeConfirmationRepository {
  const PreconfirmedAgeConfirmationRepository();
  @override
  Future<bool> hasConfirmed(String uid) async => true;
  @override
  Future<void> confirm(String uid) async {}
}

final ageConfirmationRepositoryProvider = Provider<AgeConfirmationRepository>(
  (ref) => kSupabase
      ? SupabaseAgeConfirmationRepository(ref.watch(supabaseClientProvider))
      : FirestoreAgeConfirmationRepository(ref.watch(firestoreProvider)),
);

/// Per account: has this person confirmed they are 18 or older? A failed
/// check counts as "not yet", so the person is asked rather than let through.
final ageConfirmedProvider = FutureProvider.family<bool, String>((ref, uid) async {
  try {
    return await ref.read(ageConfirmationRepositoryProvider).hasConfirmed(uid);
  } catch (e) {
    reportFailure('age confirmation check failed', e);
    return false;
  }
});
