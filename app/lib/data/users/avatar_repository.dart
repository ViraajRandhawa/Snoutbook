import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/env/backend.dart';
import '../ai_client/ai_client.dart';
import '../comments/report.dart';
import '../supabase/client.dart';
import '../supabase/supabase_avatar_repository.dart';

/// Profile photos for accounts (sb31 item 5). Supabase only: berry stores
/// them after the explicit-photo filter (`PUT /v1/me/avatar`) and sets
/// `profiles.avatar_path`; the app only reads the path. The Firebase backend
/// has none ([NoAvatarRepository]): everything falls back to the initial.
abstract class AvatarRepository {
  /// False where profile photos don't exist: no Settings row, no prompt.
  bool get supported;

  /// [uid]'s photo path in the `avatars` bucket, or null.
  Future<String?> pathOf(String uid);

  /// Sets the signed-in person's photo to [squareJpeg]; returns its new path.
  /// Throws [PhotoNotAllowedException] when the filter refuses it.
  Future<String> upload(Uint8List squareJpeg);

  /// Takes the signed-in person's photo away.
  Future<void> remove();

  /// Reports the profile photo of [dogId]'s registrant, seen on its page.
  Future<void> report({required String dogId, required ReportReason reason});
}

class NoAvatarRepository implements AvatarRepository {
  const NoAvatarRepository();

  @override
  bool get supported => false;

  @override
  Future<String?> pathOf(String uid) => Future.value(null);

  @override
  Future<String> upload(Uint8List squareJpeg) =>
      throw UnsupportedError('No profile photos on this backend');

  @override
  Future<void> remove() => Future.value();

  @override
  Future<void> report({required String dogId, required ReportReason reason}) =>
      Future.value();
}

final avatarRepositoryProvider = Provider<AvatarRepository>(
  (ref) => kSupabase
      ? SupabaseAvatarRepository(
          ref.watch(supabaseClientProvider), ref.watch(aiClientProvider))
      : const NoAvatarRepository(),
);

final _avatarPath = RegExp(r'^[0-9a-f-]{36}/[0-9a-f]{32}\.jpg$');

/// The public URL of a profile photo at [path], or null for a path that is
/// not one the service writes.
String? avatarUrl(String path, {String base = kSupabaseUrl}) =>
    _avatarPath.hasMatch(path) ? '$base/storage/v1/object/public/avatars/$path' : null;
