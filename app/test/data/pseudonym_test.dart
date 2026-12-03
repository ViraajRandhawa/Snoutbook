import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';

/// The service has a Python port of [pseudonymFor] for the leaderboard
/// (round 7). These vectors are pinned on both sides so the two stay equal.
void main() {
  test('pseudonymFor matches the service port', () {
    expect(pseudonymFor('u1'), 'Happy Buddy');
    expect(pseudonymFor('me'), 'Snug Visitor');
    expect(pseudonymFor('Xy9QpL2mN0aBcDeFgHiJkLmNoP12'), 'Lucky Companion');
    expect(pseudonymFor('é✓'), 'Brave Companion');
  });
}
