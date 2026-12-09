import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../push/push_repository.dart';

/// Push on Supabase (ADR-0049 § 6), iOS only: the APNs device token from
/// `ios/Runner/ApnsPlugin.swift`, stored in `push_devices` through
/// `save_push_device`; a topic `nearNew_<gh5>` / `nearSeen_<gh5>` is a
/// `push_cells` row. Berry sends straight to APNs (app/admin/supa/push.py).
/// Android has no push in this build yet (ADR-0049).
class SupabasePushRepository implements PushRepository {
  SupabasePushRepository(this._db, {MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName) {
    _channel.setMethodCallHandler(_onCall);
    unawaited(_invoke<void>('start'));
  }

  static const channelName = 'snoutbook/apns';

  /// How long to wait for iOS to hand over the token (no network: never).
  static const tokenWait = Duration(seconds: 20);

  final sb.SupabaseClient _db;
  final MethodChannel _channel;
  final _taps = StreamController<Map<String, Object?>>.broadcast();

  /// The token [token] last returned: [subscribe] needs it for the row.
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
  Future<String?> token() async {
    try {
      final t = await _invoke<String>('token').timeout(tokenWait);
      if (t != null && t.isNotEmpty) _token = t;
      return t == null || t.isEmpty ? null : t;
    } on TimeoutException {
      return null;
    }
  }

  /// `nearNew_tdr1v` -> (nearNew, tdr1v); null for anything else.
  @visibleForTesting
  static (String, String)? cellOf(String topic) {
    final m = RegExp(r'^(nearNew|nearSeen)_([0-9b-hjkmnp-z]{5})$').firstMatch(topic);
    return m == null ? null : (m.group(1)!, m.group(2)!);
  }

  @override
  Future<void> subscribe(String topic) async {
    final cell = cellOf(topic);
    final device = _token ?? await token();
    if (cell == null || device == null) {
      throw StateError('push: no token or not a cell topic: $topic');
    }
    await _db.from('push_cells').upsert(
        {'token': device, 'kind': cell.$1, 'cell': cell.$2},
        ignoreDuplicates: true);
  }

  @override
  Future<void> unsubscribe(String topic) async {
    final cell = cellOf(topic);
    final device = _token;
    if (cell == null || device == null) return;
    await _db
        .from('push_cells')
        .delete()
        .eq('token', device)
        .eq('kind', cell.$1)
        .eq('cell', cell.$2);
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
    await _db.rpc<void>('save_push_device', params: {
      'p_token': token,
      'p_platform': 'ios',
      'p_dog_scanned': dogScanned,
    });
  }

  @override
  Future<void> removeToken(String uid, String token) async {
    await _db.from('push_devices').delete().eq('token', token);
  }

  @override
  Stream<Map<String, Object?>> taps() async* {
    final first = await _invoke<Map<Object?, Object?>>('launchTap');
    if (first != null) yield Map<String, Object?>.from(first);
    yield* _taps.stream;
  }
}
