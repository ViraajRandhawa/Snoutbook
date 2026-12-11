import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/supabase/secure_session_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

class _Secure implements SecretStore {
  final values = <String, String>{};
  bool broken = false;

  void _check() {
    if (broken) throw Exception('keystore unavailable');
  }

  @override
  Future<String?> read(String key) async {
    _check();
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    _check();
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _check();
    values.remove(key);
  }
}

class _Prefs extends sb.LocalStorage {
  _Prefs([this.value]);

  String? value;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => value != null;

  @override
  Future<String?> accessToken() async => value;

  @override
  Future<void> persistSession(String persistSessionString) async =>
      value = persistSessionString;

  @override
  Future<void> removePersistedSession() async => value = null;
}

void main() {
  const key = 'sb-abc-auth-token';

  test("Supabase's key for the project", () {
    expect(sessionKeyFor('https://abc.supabase.co'), key);
  });

  test('a session from an older version moves to the secure store, once (L2)',
      () async {
    final secure = _Secure();
    final prefs = _Prefs('old-session');
    final storage =
        SecureSessionStorage(key: key, secure: secure, legacy: prefs);
    await storage.initialize();
    expect(await storage.accessToken(), 'old-session');
    expect(secure.values[key], 'old-session');
    expect(prefs.value, isNull, reason: 'no plain copy left');

    await storage.persistSession('new-session');
    expect(secure.values[key], 'new-session');
    expect(prefs.value, isNull);

    await storage.removePersistedSession();
    expect(await storage.hasAccessToken(), isFalse);
    expect(secure.values, isEmpty);
  });

  test('a broken secure store keeps the person signed in on the old one',
      () async {
    final secure = _Secure()..broken = true;
    final prefs = _Prefs('old-session');
    final storage =
        SecureSessionStorage(key: key, secure: secure, legacy: prefs);
    await storage.initialize();
    expect(await storage.accessToken(), 'old-session');

    await storage.persistSession('new-session');
    expect(prefs.value, 'new-session');

    // Next run, the store works again: the newest session moves over.
    secure.broken = false;
    secure.values[key] = 'stale';
    final next = SecureSessionStorage(key: key, secure: secure, legacy: prefs);
    await next.initialize();
    expect(await next.accessToken(), 'new-session');
    expect(secure.values[key], 'new-session');
    expect(prefs.value, isNull);
  });

  test('signed out: nothing at all', () async {
    final storage =
        SecureSessionStorage(key: key, secure: _Secure(), legacy: _Prefs());
    await storage.initialize();
    expect(await storage.hasAccessToken(), isFalse);
    expect(await storage.accessToken(), isNull);
  });
}
