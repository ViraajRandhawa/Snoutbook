import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../push/push_repository.dart';
import '../../core/env/backend.dart';
import '../../core/errors/crash_reporter.dart';

/// Push on Supabase (ADR-0049 § 6), iOS only: the APNs device token from
/// `ios/Runner/ApnsPlugin.swift`, stored in `push_devices` through
/// `save_push_device`; a topic `nearNew_<gh5>` / `nearSeen_<gh5>` is a
/// `push_cells` row. Berry sends straight to APNs (app/admin/supa/push.py).
/// Android has no push in this build yet (ADR-0049).
class SupabasePushRepository
    implements PushRepository, PushPrefsWriter, PushRefusal {
  SupabasePushRepository(
    this._db, {
    MethodChannel? channel,
    http.Client? client,
    this.url = kSupabaseUrl,
    this.anonKey = kSupabaseAnonKey,
    this.retryAfter = const Duration(seconds: 3),
  })  : _channel = channel ?? const MethodChannel(channelName),
        _http = client ?? http.Client() {
    _channel.setMethodCallHandler(_onCall);
    unawaited(_invoke<void>('start'));
  }

  static const channelName = 'snoutbook/apns';

  /// How long to wait for iOS to hand over the token (no network: never).
  static const tokenWait = Duration(seconds: 20);

  final sb.SupabaseClient _db;
  final MethodChannel _channel;
  final http.Client _http;
  final String url;
  final String anonKey;
  final Duration retryAfter;
  final _taps = StreamController<Map<String, Object?>>.broadcast();

  /// The token [token] last returned: [subscribe] needs it for the row. It
  /// stays good while iOS can't be asked (no network).
  String? _token;

  Future<T?> _invoke<T>(String method) async {
    try {
      return await _channel.invokeMethod<T>(method);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<dynamic> _onCall(MethodCall call) async {
    if (call.method == 'tap' && call.arguments is Map<Object?, Object?>) {
      _taps.add(Map<String, Object?>.from(call.arguments as Map<Object?, Object?>));
    }
  }

  static bool _granted(String? status) =>
      status == 'authorized' || status == 'provisional';

  @override
  Future<bool> requestPermission() async =>
      await _invoke<bool>('request') ?? false;

  @override
  Future<bool> allowed() async => _granted(await _invoke<String>('status'));

  @override
  Future<bool> canAsk() async =>
      await _invoke<String>('status') == 'notDetermined';

  @override
  Future<bool> refused() async => await _invoke<String>('status') == 'denied';

  @override
  Future<String?> token() async {
    try {
      final t = await _invoke<String>('token').timeout(tokenWait);
      if (t != null && t.isNotEmpty) _token = t;
      return _token;
    } on TimeoutException {
      return _token;
    }
  }

  /// `nearNew_tdr1v` -> (nearNew, tdr1v); null for anything else.
  @visibleForTesting
  static (String, String)? cellOf(String topic) {
    final m = RegExp(r'^(nearNew|nearSeen)_([0-9b-hjkmnp-z]{5})$').firstMatch(topic);
    return m == null ? null : (m.group(1)!, m.group(2)!);
  }

  /// Rows of the signed-in person only: with no session nothing is sent
  /// (it would go as anon and come back 401), and a refusal for want of one
  /// is a [PushSignedOut], which the caller does not retry.
  Future<void> _asUser(Future<void> Function() write) async {
    if (_db.auth.currentSession == null) throw const PushSignedOut();
    try {
      await write();
    } on sb.PostgrestException catch (e) {
      if (signedOutError(e)) throw const PushSignedOut();
      rethrow;
    }
  }

  /// 401 / permission denied (the anon role) / an expired or bad JWT.
  @visibleForTesting
  static bool signedOutError(sb.PostgrestException e) =>
      e.code == '42501' ||
      e.code == '401' ||
      (e.code ?? '').startsWith('PGRST30');

  @override
  Future<void> subscribe(String topic) async {
    final cell = cellOf(topic);
    if (cell == null) throw StateError('push: not a cell topic: $topic');
    if (_db.auth.currentSession == null) throw const PushSignedOut();
    final device = _token ?? await token();
    if (device == null) throw StateError('push: no token for $topic');
    await _asUser(() => _db.from('push_cells').upsert(
        {'token': device, 'kind': cell.$1, 'cell': cell.$2},
        ignoreDuplicates: true));
  }

  @override
  Future<void> unsubscribe(String topic) async {
    final cell = cellOf(topic);
    final device = _token;
    if (cell == null || device == null) return;
    await _asUser(() => _db
        .from('push_cells')
        .delete()
        .eq('token', device)
        .eq('kind', cell.$1)
        .eq('cell', cell.$2));
  }

  @override
  Future<void> deleteToken() async {
    _token = null;
    await _invoke<void>('unregister');
  }

  @override
  Future<void> saveToken(String uid, String token,
      {required bool dogScanned}) async {
    _token = token;
    await _asUser(() => _db.rpc<void>('save_push_device', params: {
          'p_token': token,
          'p_platform': 'ios',
          'p_dog_scanned': dogScanned,
        }));
  }

  @override
  Future<void> savePrefs(
    String uid,
    String token, {
    required bool dogScanned,
    required bool comments,
    required bool weekly,
  }) async {
    _token = token;
    await _asUser(() => _db.rpc<void>('save_push_device', params: {
          'p_token': token,
          'p_platform': 'ios',
          'p_dog_scanned': dogScanned,
          'p_comments': comments,
          'p_weekly': weekly,
        }));
  }

  @override
  Future<void> removeToken(String uid, String token) =>
      _asUser(() => _db.from('push_devices').delete().eq('token', token));

  /// The phone stops taking notifications now. The server's row (its cells go
  /// with it) is deleted afterwards with this account's token, kept for it:
  /// row level security stops that token touching a row the next account has
  /// taken over.
  @override
  Future<Future<void> Function()> detach(
      String uid, String? token, List<String> topics) async {
    final access = _db.auth.currentSession?.accessToken;
    await deleteToken();
    if (token == null || access == null) return () async {};
    return () => removeWith(access, token);
  }

  /// Three tries. A row left behind is harmless: the phone is unregistered,
  /// and the next sign-in on it takes the row over.
  @visibleForTesting
  Future<void> removeWith(String access, String token) async {
    final at = Uri.parse('$url/rest/v1/push_devices')
        .replace(queryParameters: {'token': 'eq.$token'});
    Object? last;
    StackTrace? lastStack;
    for (var attempt = 1; attempt <= 3; attempt++) {
      try {
        final r = await _http.delete(at, headers: {
          'apikey': anonKey,
          'Authorization': 'Bearer $access',
        });
        if (r.statusCode < 500) return;
        last = 'HTTP ${r.statusCode}';
        lastStack = null;
      } on Object catch (e, st) {
        last = e;
        lastStack = st;
      }
      if (attempt < 3) await Future<void>.delayed(retryAfter * attempt);
    }
    // Once, after the last try.
    reportFailure('push: row not removed', last!, lastStack);
  }

  @override
  Stream<Map<String, Object?>> taps() async* {
    final first = await _invoke<Map<Object?, Object?>>('launchTap');
    if (first != null) yield Map<String, Object?>.from(first);
    yield* _taps.stream;
  }
}
