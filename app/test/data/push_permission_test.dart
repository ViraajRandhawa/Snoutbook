import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/push/push_repository.dart';

void main() {
  bool can(AuthorizationStatus s, {bool android = false, bool asked = false}) =>
      FirebasePushRepository.canAskFrom(s, android: android, askedHere: asked);

  test('iOS asks only before the first answer', () {
    expect(can(AuthorizationStatus.notDetermined), isTrue);
    expect(can(AuthorizationStatus.denied), isFalse);
    expect(can(AuthorizationStatus.authorized), isFalse);
  });

  test('Android 13 says denied before the first ask: Allow still prompts',
      () {
    expect(can(AuthorizationStatus.denied, android: true), isTrue);
  });

  test('Android after one ask: only the phone settings can turn it on', () {
    expect(
      can(AuthorizationStatus.denied, android: true, asked: true),
      isFalse,
    );
    expect(can(AuthorizationStatus.authorized, android: true), isFalse);
  });
}
