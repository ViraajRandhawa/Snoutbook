import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../core/format/text_limits.dart';
import '../auth/app_user.dart';
import '../users/age_confirmation_repository.dart';
import '../users/user_repository.dart';

/// `profiles` in place of `users/{uid}` (ADR-0049).
class SupabaseUserRepository implements UserRepository {
  SupabaseUserRepository(this._db);
  final sb.SupabaseClient _db;

  /// [ensureProfile] under way: sign-in no longer waits for it, so reading or
  /// writing the name does.
  Future<void> _ensuring = Future<void>.value();

  Future<void> _ensured() => _ensuring.then((_) {}, onError: (_) {});

  @override
  Future<void> ensureProfile(AppUser user) => _ensuring = _ensure(user);

  Future<void> _ensure(AppUser user) async {
    final row = await _db.from('profiles').select('id').eq('id', user.uid).maybeSingle();
    if (row != null) return;
    // The row goes in even without a usable name (H10): a person with no
    // profile row can't set an avatar or be named. No name is null, "not
    // chosen yet" (20261211100200_profile_name.sql, sb37's #113: merge that
    // first), and the database takes at most 40 code points. A generated or
    // stand-in name counts as none, as in DisplayNames.save.
    final real = realName(user.displayName);
    await _db.from('profiles').upsert(
      {'id': user.uid, 'display_name': real == null ? null : clampRunes(real, kMaxNameLength)},
      onConflict: 'id',
      ignoreDuplicates: true,
    );
  }

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {
    await _ensured();
    await _db
        .from('profiles')
        .update({'display_name': clampRunes(displayName.trim(), kMaxNameLength)})
        .eq('id', uid);
  }

  @override
  Future<String?> displayNameOf(String uid) async {
    try {
      await _ensured();
      final row =
          await _db.from('profiles').select('display_name').eq('id', uid).maybeSingle();
      return row?['display_name'] as String?;
    } catch (_) {
      return null;
    }
  }
}

/// `consents` in place of `users/{uid}/private/consent`.
class SupabaseAgeConfirmationRepository implements AgeConfirmationRepository {
  SupabaseAgeConfirmationRepository(this._db);
  final sb.SupabaseClient _db;

  static String _key(String uid) => 'adult_confirmed_$uid';

  @override
  Future<bool> hasConfirmed(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_key(uid)) ?? false) return true;
    final row = await _db.from('consents').select('user_id').eq('user_id', uid).maybeSingle();
    final confirmed = row != null;
    if (confirmed) await prefs.setBool(_key(uid), true);
    return confirmed;
  }

  @override
  Future<void> confirm(String uid) async {
    await (await SharedPreferences.getInstance()).setBool(_key(uid), true);
    unawaited(_db
        .from('consents')
        .upsert({'user_id': uid}, onConflict: 'user_id', ignoreDuplicates: true)
        .then((_) {}, onError: (Object e) => debugPrint('consents write failed for $uid: $e')));
  }
}
