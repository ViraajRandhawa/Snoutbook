import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// Where a secret string is kept: the Keychain / Android Keystore in the app,
/// a map in tests.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class KeychainStore implements SecretStore {
  const KeychainStore();

  // After the first unlock since boot (a push can start the app in the
  // background), and never restored onto another device.
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Supabase's own key for the session: `sb-<project ref>-auth-token`.
String sessionKeyFor(String supabaseUrl) =>
    'sb-${Uri.parse(supabaseUrl).host.split('.').first}-auth-token';

/// The Supabase session, whose refresh token keeps someone signed in for
/// months, in the Keychain / Keystore instead of the plain app preferences
/// that backups and a rooted phone can read (security L2).
///
/// A session saved by an older version is moved over once, so nobody is
/// signed out by the update. If the secure store fails on a phone, the old
/// preferences keep the session for that run rather than signing anyone out;
/// the next run moves it back.
///
/// The iOS Keychain outlives the app: a reinstall must not bring back the
/// last owner's session, so a fresh install clears it first ([firstRun],
/// the app's preferences, which go with the app). A sign-out whose secure
/// delete failed leaves [_signedOut] in the preferences, so the old copy
/// can't sign anyone back in on the next start.
class SecureSessionStorage extends sb.LocalStorage {
  SecureSessionStorage({
    required this.key,
    SecretStore secure = const KeychainStore(),
    sb.LocalStorage? legacy,
    Future<bool> Function()? firstRun,
  })  : _secure = secure,
        _legacy = legacy ?? sb.SharedPreferencesLocalStorage(persistSessionKey: key),
        _firstRun = firstRun ?? _firstRunHere;

  final String key;
  final SecretStore _secure;
  final sb.LocalStorage _legacy;
  final Future<bool> Function() _firstRun;

  /// Kept in the preferences in place of a session: signed out, whatever the
  /// secure store still holds.
  static const _signedOut = '';

  static const _installedKey = 'session-store-installed';

  /// True once per install, on the first start of this version or later.
  static Future<bool> _firstRunHere() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_installedKey) ?? false) return false;
    await prefs.setBool(_installedKey, true);
    return true;
  }

  /// The session as last read or written: read once at start.
  String? _session;

  /// The secure store failed this run: the preferences stand in.
  bool _fallback = false;

  @override
  Future<void> initialize() async {
    await _legacy.initialize();
    final old = await _legacy.accessToken();
    try {
      if (old == _signedOut) {
        await _secure.delete(key);
        await _legacy.removePersistedSession();
        _session = null;
        return;
      }
      // A session an older version saved is still in the preferences: an
      // update, not an install, so there is nothing stale to clear.
      if (await _firstRun() && old == null) await _secure.delete(key);
      _session = await _secure.read(key);
      if (old != null) {
        // Saved by an older version, or in a run whose secure store failed:
        // either way the newest copy.
        await _secure.write(key, old);
        _session = old;
        await _legacy.removePersistedSession();
      }
    } on Object {
      _fallback = true;
      _session = old == _signedOut ? null : old;
    }
  }

  @override
  Future<bool> hasAccessToken() async => _session != null;

  @override
  Future<String?> accessToken() async => _session;

  @override
  Future<void> persistSession(String persistSessionString) async {
    _session = persistSessionString;
    if (!_fallback) {
      try {
        await _secure.write(key, persistSessionString);
        return;
      } on Object {
        _fallback = true;
      }
    }
    await _legacy.persistSession(persistSessionString);
  }

  @override
  Future<void> removePersistedSession() async {
    _session = null;
    try {
      await _secure.delete(key);
      await _legacy.removePersistedSession();
    } on Object {
      // The copy left behind must not sign anyone back in next start.
      await _legacy.persistSession(_signedOut);
    }
  }
}
