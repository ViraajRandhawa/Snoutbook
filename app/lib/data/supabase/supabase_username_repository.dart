import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../users/username_repository.dart';
import 'rows.dart';

/// `profiles.username` through its RPCs (migration 20261211130000_usernames.sql).
/// Clients can't write the column; `set_username` is the only way in.
class SupabaseUsernameRepository implements UsernameRepository {
  SupabaseUsernameRepository(this._db);
  final sb.SupabaseClient _db;

  /// [usernameOf] calls waiting for the next [_flush].
  Map<String, Completer<String?>>? _batch;

  /// The server reads at most this many ids a call.
  static const _perCall = 200;

  @override
  bool get supported => true;

  @override
  Future<MyUsername> mine(String uid) async {
    final row = await _db
        .from('profiles')
        .select('username, username_set_at, display_name')
        .eq('id', uid)
        .maybeSingle();
    return MyUsername(row?['username'] as String?, time(row?['username_set_at']),
        named: row?['display_name'] != null);
  }

  @override
  Future<UsernameStatus> status(String name) async => UsernameStatus.parse(
      await _db.rpc<String>('username_status', params: {'p_username': name}));

  @override
  Future<UsernameStatus> claim(String name) async => UsernameStatus.parse(
      await _db.rpc<String>('set_username', params: {'p_username': name}));

  @override
  Future<String?> usernameOf(String uid) {
    var batch = _batch;
    if (batch == null) {
      batch = _batch = {};
      // After the frame's other rows have asked too.
      scheduleMicrotask(_flush);
    }
    return (batch[uid] ??= Completer<String?>()).future;
  }

  Future<void> _flush() async {
    final batch = _batch!;
    _batch = null;
    final ids = batch.keys.toList();
    for (var i = 0; i < ids.length; i += _perCall) {
      final part = ids.sublist(i, i + _perCall > ids.length ? ids.length : i + _perCall);
      try {
        final rows = await _db.rpc<List<dynamic>>('usernames', params: {'p_ids': part});
        final found = {
          for (final r in rows.cast<Map<String, dynamic>>())
            r['id'] as String: r['username'] as String?,
        };
        for (final id in part) {
          batch[id]!.complete(found[id]);
        }
      } on Object catch (e, st) {
        for (final id in part) {
          batch[id]!.completeError(e, st);
        }
      }
    }
  }
}
