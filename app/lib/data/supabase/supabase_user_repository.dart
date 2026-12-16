import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../core/format/text_limits.dart';
import '../auth/app_user.dart';
import '../users/age_confirmation_repository.dart';
import '../users/user_repository.dart';
import '../../core/errors/crash_reporter.dart';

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
    try {
      await _db
          .from('profiles')
          .update({'display_name': clampRunes(displayName.trim(), kMaxNameLength)})
          .eq('id', uid);
    } on sb.PostgrestException catch (e) {
      // tg_profile_name: "name is reserved" (23514).
      if (e.code == '23514' && e.message.contains('reserved')) {
        throw const ReservedNameException();
      }
      rethrow;
    }
  }

  /// Null: no name, or the server refused the read (then the sheet still
  /// asks, as before). A read that never reached the server throws, so
  /// offline is not taken for "no name" and nobody is held in a sheet whose
  /// Save can't get through (M29).
  @override
  Future<String?> displayNameOf(String uid) async {
    await _ensured();
    try {
      final row =
          await _db.from('profiles').select('display_name').eq('id', uid).maybeSingle();
      return row?['display_name'] as String?;
    } on sb.PostgrestException catch (e) {
      reportFailure('profile name unread', e);
      return null;
    }
  }
}

/// `consents` in place of `users/{uid}/private/consent`.
class SupabaseAgeConfirmationRepository implements AgeConfirmationRepository {
  SupabaseAgeConfirmationRepository(this._db);
  final sb.SupabaseClient _db;

  static String _key(String uid) => 'adult_confirmed_$uid';

  /// Set once the server holds the confirmation too.
  static String _savedKey(String uid) => 'adult_confirmed_saved_$uid';

  @override
  Future<bool> hasConfirmed(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_key(uid)) ?? false) {
      // Confirmed on this phone; a save that never reached the server is
      // tried again at each check until it does (M31).
      if (!(prefs.getBool(_savedKey(uid)) ?? false)) unawaited(_save(uid, prefs));
      return true;
    }
    final row = await _db.from('consents').select('user_id').eq('user_id', uid).maybeSingle();
    final confirmed = row != null;
    if (confirmed) {
      await prefs.setBool(_key(uid), true);
      await prefs.setBool(_savedKey(uid), true);
    }
    return confirmed;
  }

  @override
  Future<void> confirm(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key(uid), true);
    // The gate doesn't wait for the server: offline, they still get in, and
    // the save is tried again later.
    unawaited(_save(uid, prefs));
  }

  /// One save at a time per person, and one report per launch, however
  /// often the gate checks.
  final _saving = <String, Future<void>>{};
  final _reported = <String>{};

  Future<void> _save(String uid, SharedPreferences prefs) =>
      _saving[uid] ??= _saveOnce(uid, prefs).whenComplete(() => _saving.remove(uid));

  Future<void> _saveOnce(String uid, SharedPreferences prefs) async {
    try {
      await _db
          .from('consents')
          .upsert({'user_id': uid}, onConflict: 'user_id', ignoreDuplicates: true)
          .timeout(const Duration(seconds: 15));
      await prefs.setBool(_savedKey(uid), true);
    } on Object catch (e) {
      if (_reported.add(uid)) reportFailure('consents write failed', e);
    }
  }
}
