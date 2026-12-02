import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dogs/dog_repository.dart' show firestoreProvider;

/// Push notifications (round 7): the phone's FCM token, the topics it listens
/// on, and `pushTokens/{uid}`, which the service reads to send "your dog was
/// scanned". Everything the app does with FCM goes through here, so tests use
/// a fake.
abstract class PushRepository {
  /// Asks the phone's permission (iOS, Android 13+); true when granted.
  Future<bool> requestPermission();

  /// Whether the phone currently lets Snoutbook notify, without asking.
  Future<bool> allowed();

  /// This install's FCM token, or null when the phone can't get one (no
  /// network, no APNs on iOS yet).
  Future<String?> token();

  Future<void> subscribe(String topic);
  Future<void> unsubscribe(String topic);

  /// Drops this install's token, so nothing more reaches it.
  Future<void> deleteToken();

  /// Adds [token] to `pushTokens/{uid}` and sets the "your dog was scanned"
  /// choice there.
  Future<void> saveToken(String uid, String token, {required bool dogScanned});

  /// Takes [token] off `pushTokens/{uid}`.
  Future<void> removeToken(String uid, String token);

  /// The `data` of a notification the person tapped: first the one that
  /// opened the app, then any tapped while it was running.
  Stream<Map<String, Object?>> taps();
}

/// `pushTokens/{uid}` holds
/// `{tokens: {<token>: {platform, at}}, dogScanned, updatedAt}`.
/// Owner writes only; the service reads it.
class FirebasePushRepository implements PushRepository {
  FirebasePushRepository(this._messaging, this._db);

  final FirebaseMessaging _messaging;
  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> _doc(String uid) =>
      _db.collection('pushTokens').doc(uid);

  static bool _granted(NotificationSettings s) =>
      s.authorizationStatus == AuthorizationStatus.authorized ||
      s.authorizationStatus == AuthorizationStatus.provisional;

  @override
  Future<bool> requestPermission() async {
    final settings = await _messaging.requestPermission();
    // iOS shows nothing while the app is open unless told to.
    await _messaging.setForegroundNotificationPresentationOptions(
        alert: true, badge: true, sound: true);
    return _granted(settings);
  }

  @override
  Future<bool> allowed() async =>
      _granted(await _messaging.getNotificationSettings());

  @override
  Future<String?> token() async {
    if (defaultTargetPlatform == TargetPlatform.iOS &&
        await _messaging.getAPNSToken() == null) {
      return null;
    }
    return _messaging.getToken();
  }

  @override
  Future<void> subscribe(String topic) => _messaging.subscribeToTopic(topic);

  @override
  Future<void> unsubscribe(String topic) =>
      _messaging.unsubscribeFromTopic(topic);

  @override
  Future<void> deleteToken() => _messaging.deleteToken();

  @override
  Future<void> saveToken(String uid, String token,
      {required bool dogScanned}) {
    return _doc(uid).set(<String, Object?>{
      'tokens': <String, Object?>{
        token: <String, Object?>{
          'platform': defaultTargetPlatform == TargetPlatform.iOS
              ? 'ios'
              : 'android',
          'at': FieldValue.serverTimestamp(),
        },
      },
      'dogScanned': dogScanned,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  @override
  Future<void> removeToken(String uid, String token) {
    // A token holds ':' and '-', so it goes in as one path segment.
    return _doc(uid).update(<Object, Object?>{
      FieldPath(<String>['tokens', token]): FieldValue.delete(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Stream<Map<String, Object?>> taps() async* {
    final first = await _messaging.getInitialMessage();
    if (first != null) yield Map<String, Object?>.of(first.data);
    yield* FirebaseMessaging.onMessageOpenedApp
        .map((m) => Map<String, Object?>.of(m.data));
  }
}

/// Null where Firebase isn't set up (widget tests): push then does nothing.
final pushRepositoryProvider = Provider<PushRepository?>((ref) {
  try {
    if (Firebase.apps.isEmpty) return null;
    return FirebasePushRepository(
        FirebaseMessaging.instance, ref.watch(firestoreProvider));
  } on Object {
    return null;
  }
});
