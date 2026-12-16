import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/format/text_limits.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/supabase/supabase_auth_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/shell/application/display_name.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// 57 Devanagari code points: far fewer graphemes, so a field counting what
/// the eye sees lets it through.
final _long = 'नमस्ते' * 9 + 'राम';

class _Auth implements AuthRepository {
  final names = <String>[];

  /// save() reads the old name so it can put it back if the new one is
  /// refused (sb39); no one is signed in here.
  @override
  Future<AppUser?> currentUser() async => null;

  @override
  Future<void> updateDisplayName(String displayName) async =>
      names.add(displayName);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Users implements UserRepository {
  final names = <String>[];

  @override
  Future<void> updateDisplayName(String uid, String displayName) async =>
      names.add(displayName);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  test('the test name is longer than the profile takes', () {
    expect(runeLength(_long), greaterThan(kMaxNameLength));
  });

  test('a long Google or Apple name is cut to 40 code points (H10)', () {
    final user = sb.User.fromJson({
      'id': 'u1',
      'app_metadata': <String, dynamic>{},
      'user_metadata': {'full_name': _long},
      'aud': 'authenticated',
      'created_at': '2026-12-11T00:00:00Z',
    });
    final me = SupabaseAuthRepository.map(user)!;
    expect(runeLength(me.displayName), kMaxNameLength);
    expect(_long.startsWith(me.displayName), isTrue);
  });

  test('a saved name is cut to 40 code points in Auth and the profile (H10)',
      () async {
    SharedPreferences.setMockInitialValues({});
    final auth = _Auth();
    final users = _Users();
    final names = DisplayNames(
      auth: auth,
      users: users,
      refreshBoard: () async {},
    );
    await names.save('u1', _long);
    expect(runeLength(auth.names.single), kMaxNameLength);
    expect(users.names.single, auth.names.single);
  });

  test('a name that fits is kept as typed', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = _Auth();
    final names =
        DisplayNames(auth: auth, users: _Users(), refreshBoard: () async {});
    await names.save('u1', '  Priya   Nair ');
    expect(auth.names.single, 'Priya Nair');
  });
}
