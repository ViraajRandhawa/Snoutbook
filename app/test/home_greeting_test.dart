import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/features/home/presentation/home_screen.dart';

void main() {
  test('greets a real display name by first name', () {
    expect(
      greetingName(const AppUser(uid: 'u1', displayName: 'Priya Sharma')),
      'Priya',
    );
  });

  test('no greeting for the generated pseudonym', () {
    const uid = 'anon-123';
    expect(
      greetingName(AppUser(uid: uid, displayName: pseudonymFor(uid))),
      isNull,
    );
  });

  test('no greeting when signed out or nameless', () {
    expect(greetingName(null), isNull);
    expect(greetingName(const AppUser(uid: 'u2', displayName: ' ')), isNull);
  });
}
