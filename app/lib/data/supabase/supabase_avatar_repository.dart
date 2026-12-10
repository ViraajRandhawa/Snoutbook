import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../ai_client/ai_client.dart';
import '../comments/report.dart';
import '../users/avatar_repository.dart';

/// `profiles.avatar_path` and the `avatars` bucket (migration
/// `20261210000700_avatars.sql`). Writes go through berry, which runs the
/// explicit-photo filter; the database won't take them from the app.
class SupabaseAvatarRepository implements AvatarRepository {
  SupabaseAvatarRepository(this._db, this._ai);
  final sb.SupabaseClient _db;
  final AiClient _ai;

  @override
  bool get supported => true;

  @override
  Future<String?> pathOf(String uid) async {
    try {
      final row =
          await _db.from('profiles').select('avatar_path').eq('id', uid).maybeSingle();
      return row?['avatar_path'] as String?;
    } catch (_) {
      return null; // the initial stands in
    }
  }

  @override
  Future<String> upload(Uint8List squareJpeg) => _ai.putAvatar(squareJpeg);

  @override
  Future<void> remove() => _ai.deleteAvatar();

  /// The database fills in whose photo it is (the dog's registrant) and which.
  @override
  Future<void> report({required String dogId, required ReportReason reason}) async {
    await _db.from('reports').insert({
      'target_type': 'avatar',
      'dog_id': dogId,
      'body_snapshot': '',
      'reason': reason.wireValue,
    });
  }
}
