import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/env/backend.dart';
import '../dogs/dog_repository.dart' show firestoreProvider;
import '../supabase/client.dart';
import '../supabase/supabase_push_repository.dart';
import '../../core/errors/crash_reporter.dart';

/// Push notifications (round 7): the phone's FCM token, the topics it listens
/// on, and `pushTokens/{uid}`, which the service reads to send "your dog was
/// scanned". Everything the app does with FCM goes through here, so tests use
/// a fake.
/// A push write the server can only take from a signed-in person, asked for
/// with nobody signed in (or refused for want of a session: 401, 42501, an
/// expired JWT). Trying again can't help until someone signs in, so the
/// caller stops rather than retries (sb31: bursts of 401s on `push_cells`).
class PushSignedOut implements Exception {
  const PushSignedOut();
  @override
  String toString() => 'PushSignedOut';
}

abstract class PushRepository {
  /// Asks the phone's permission (iOS, Android 13+); true when granted.
  Future<bool> requestPermission();

  /// Whether the phone currently lets Snoutbook notify, without asking.
  Future<bool> allowed();

  /// Whether [requestPermission] would still show the phone's prompt: true
  /// until the person has answered it once (after a refusal only the phone's
  /// own settings can turn notifications on).
  Future<bool> canAsk();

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

  /// Takes this phone off [uid] at sign-out. What must happen before the
  /// session goes is done here; the returned work (the server's part) can run
  /// after it, and doesn't need the session.
  Future<Future<void> Function()> detach(
      String uid, String? token, List<String> topics);

  /// The `data` of a notification the person tapped: first the one that
  /// opened the app, then any tapped while it was running.
  Stream<Map<String, Object?>> taps();
}

/// Optional extension implemented by backends whose phone can say a clear no.
/// Kept separate from [PushRepository] so existing test fakes stay minimal.
abstract interface class PushRefusal {
  /// Whether notifications are turned off for Snoutbook in the phone's own
  /// settings (or were refused at the prompt). False when the phone was never
  /// asked, and when it gave no answer: then nobody said no.
  Future<bool> refused();
}

/// Optional extension implemented by backends that store per-device
/// `comments` and `weekly` notification prefs alongside `dog_scanned` (M3).
/// Kept separate from [PushRepository] so existing test fakes stay minimal.
abstract interface class PushPrefsWriter {
  Future<void> savePrefs(
    String uid,
    String token, {
    required bool dogScanned,
    required bool comments,
    required bool weekly,
  });
}

/// `pushTokens/{uid}` holds
/// `{tokens: {<token>: {platform, at}}, dogScanned, updatedAt}`.
/// Owner writes only; the service reads it. The rules want `updatedAt` set
/// to the server time on every write and at most 10 tokens.
class FirebasePushRepository implements PushRepository {
  FirebasePushRepository(this._messaging, this._db);

  final FirebaseMessaging _messaging;
  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> _doc(String uid) =>
      _db.collection('pushTokens').doc(uid);

  static bool _granted(NotificationSettings s) =>
      s.authorizationStatus == AuthorizationStatus.authorized ||
      s.authorizationStatus == AuthorizationStatus.provisional;

  /// Set once Snoutbook has shown Android's prompt on this install.
  static const androidAskedKey = 'push.androidAsked';

  /// Whether the phone's prompt can still show, from FCM's [status]. iOS
  /// says notDetermined until the first answer. Android 13+ says denied
  /// before the first ask as well as after a refusal, so there the prompt
  /// shows while this install has not asked yet ([askedHere]); after that,
  /// only the phone's settings can turn notifications on (sb15, #74).
  @visibleForTesting
  static bool canAskFrom(
    AuthorizationStatus status, {
    required bool android,
    required bool askedHere,
  }) {
    if (status == AuthorizationStatus.notDetermined) return true;
    return android && status == AuthorizationStatus.denied && !askedHere;
  }

  static bool get _android => defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<bool> requestPermission() async {
    if (_android) {
      await (await SharedPreferences.getInstance())
          .setBool(androidAskedKey, true);
    }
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
  Future<bool> canAsk() async {
    final status =
        (await _messaging.getNotificationSettings()).authorizationStatus;
    final askedHere = _android &&
        ((await SharedPreferences.getInstance()).getBool(androidAskedKey) ??
            false);
    return canAskFrom(status, android: _android, askedHere: askedHere);
  }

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

  /// The rules allow at most this many tokens on the doc.
  static const _maxTokens = 10;

  @override
  Future<void> saveToken(String uid, String token,
      {required bool dogScanned}) async {
    // A reinstall leaves its old token behind; past the rules' cap every
    // write would be refused, so the oldest go in the same write.
    final drop = <String>[];
    try {
      final have = (await _doc(uid).get()).data()?['tokens'];
      if (have is Map<String, dynamic> &&
          have.length >= _maxTokens &&
          !have.containsKey(token)) {
        int at(Object? v) => v is Map<String, dynamic> && v['at'] is Timestamp
            ? (v['at'] as Timestamp).millisecondsSinceEpoch
            : 0;
        final oldest = have.keys.toList()
          ..sort((x, y) => at(have[x]).compareTo(at(have[y])));
        drop.addAll(oldest.take(have.length - (_maxTokens - 1)));
      }
    } on FirebaseException {
      // No doc yet, or offline: nothing to drop.
    }
    return _doc(uid).set(<String, Object?>{
      'tokens': <String, Object?>{
        for (final old in drop) old: FieldValue.delete(),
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

  /// Firestore writes need the session, so it all happens now (this backend
  /// is frozen read-only, ADR-0049).
  @override
  Future<Future<void> Function()> detach(
      String uid, String? token, List<String> topics) async {
    try {
      for (final topic in topics) {
        await unsubscribe(topic);
      }
      if (token != null) await removeToken(uid, token);
      await deleteToken();
    } on Object catch (e) {
      reportFailure('push detach', e);
    }
    return () async {};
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
/// The Supabase build uses [SupabasePushRepository], on iOS only.
final pushRepositoryProvider = Provider<PushRepository?>((ref) {
  if (kSupabase) {
    // APNs straight from berry, iOS only (ADR-0049 § 6).
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return null;
    return SupabasePushRepository(ref.watch(supabaseClientProvider));
  }
  try {
    if (Firebase.apps.isEmpty) return null;
    return FirebasePushRepository(
        FirebaseMessaging.instance, ref.watch(firestoreProvider));
  } on Object {
    return null;
  }
});
