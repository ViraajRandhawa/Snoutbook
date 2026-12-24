// A name changed on one phone stays changed when another phone, which still
// remembers the old one, is opened (sb44).
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/shell/application/display_name.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _old = AppUser(uid: 'me', displayName: 'Asha');

/// This phone's session: what it remembers, until it asks the server.
class _Session extends FakeAuthRepository implements ServerUser {
  _Session(this.onServer) : super(initialUser: _old);
  final String? onServer;
  bool offline = false;

  @override
  Future<AppUser> serverUser() async {
    if (offline) throw const AuthFailure(AuthFailureKind.network);
    return AppUser(uid: 'me', displayName: onServer ?? '');
  }
}

class _Users implements UserRepository {
  _Users(this.name);
  String? name;

  @override
  Future<void> ensureProfile(AppUser user) async {}

  @override
  Future<String?> displayNameOf(String uid) async => name;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async =>
      name = displayName;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  DisplayNames names(AuthRepository auth, _Users users) =>
      DisplayNames(auth: auth, users: users, refreshBoard: () async {});

  test('a phone with the old name does not put it back', () async {
    final auth = _Session('Asha Kaur');
    final users = _Users('Asha Kaur');
    expect(await names(auth, users).check(_old), NameStatus.named);
    expect(users.name, 'Asha Kaur');
    // And this phone has the new one now, for Settings and its editor.
    expect((await auth.currentUser())!.name, 'Asha Kaur');
  });

  test('no name on the server: the profile keeps its own, and Auth gets it',
      () async {
    final auth = _Session(null);
    final users = _Users('Asha Kaur');
    expect(await names(auth, users).check(_old), NameStatus.named);
    expect(users.name, 'Asha Kaur');
    expect((await auth.currentUser())!.name, 'Asha Kaur');
  });

  test('offline, it leaves the name alone', () async {
    final auth = _Session('Asha Kaur')..offline = true;
    final users = _Users('Asha Kaur');
    expect(await names(auth, users).check(_old), NameStatus.named);
    expect(users.name, 'Asha Kaur');
  });

  test('a profile that is really behind still gets the Auth name', () async {
    final users = _Users('nanaki');
    expect(await names(_Session('Asha'), users).check(_old), NameStatus.named);
    expect(users.name, 'Asha');
  });
}
