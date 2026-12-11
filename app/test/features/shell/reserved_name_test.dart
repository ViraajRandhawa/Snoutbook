// Names that pose as the app or its team ("Snoutbook Team", "Admin") are
// refused by the server (display_name_reserved(), sb39). The app says to pick
// another, never touches the Auth name with one, and asks again at launch for
// an Apple or Google name the server refused.
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/shell/application/display_name.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Users implements UserRepository {
  _Users(this.name);
  String? name;
  final refused = <String>[];

  @override
  Future<void> ensureProfile(AppUser user) async {}

  @override
  Future<String?> displayNameOf(String uid) async => name;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {
    if (displayName.toLowerCase().contains('snoutbook')) {
      refused.add(displayName);
      throw const ReservedNameException();
    }
    name = displayName;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  DisplayNames names(FakeAuthRepository auth, _Users users) => DisplayNames(
        auth: auth,
        users: users,
        refreshBoard: () async {},
      );

  test('a refused name never reaches the Auth profile', () async {
    final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'me', displayName: 'Asha'));
    final users = _Users('Asha');
    await expectLater(names(auth, users).save('me', 'Snoutbook Team'),
        throwsA(isA<ReservedNameException>()));
    expect((await auth.currentUser())!.displayName, 'Asha');
    expect(users.name, 'Asha');

    await names(auth, users).save('me', 'Asha Kaur');
    expect((await auth.currentUser())!.displayName, 'Asha Kaur');
    expect(users.name, 'Asha Kaur');
  });

  test('an Apple or Google name the server refused: asked for another',
      () async {
    const user = AppUser(uid: 'me', displayName: 'Snoutbook Team');
    final auth = FakeAuthRepository(initialUser: user);
    final users = _Users(null); // the sign-in insert stored null
    expect(await names(auth, users).check(user), NameStatus.missing);
    expect(users.refused, ['Snoutbook Team']);
  });

  test('the message', () {
    expect(ReservedNameException.message, 'That name can’t be used. Pick another.');
  });
}
