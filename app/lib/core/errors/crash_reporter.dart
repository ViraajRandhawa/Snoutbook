import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Sends one report: the `log_app_error` RPC's named arguments. Completes
/// when the server has answered (a report it dropped at a cap included);
/// throws when it didn't.
typedef SendReport = Future<void> Function(Map<String, Object?> params);

/// The build this is: CI's build number (`--dart-define=APP_BUILD`, else the
/// number Flutter defines from `--build-number`), `dev` for a local build.
const String kAppBuild = String.fromEnvironment('APP_BUILD',
    defaultValue: String.fromEnvironment('FLUTTER_BUILD_NUMBER', defaultValue: 'dev'));

/// The version people see (`1.0.3`): `--dart-define=APP_VERSION`, else the
/// name Flutter defines from `--build-name`; empty when neither is set.
const String kAppVersion = String.fromEnvironment('APP_VERSION',
    defaultValue: String.fromEnvironment('FLUTTER_BUILD_NAME'));

/// Where reports wait until they are sent, across launches, and this
/// install's id.
abstract interface class ReportStore {
  Future<List<Map<String, Object?>>> load();
  Future<void> save(List<Map<String, Object?>> reports);

  /// A random id made on first launch: not the person, not the phone. A
  /// reinstall makes a new one. It lets the database rate-limit and group
  /// reports from people who aren't signed in.
  Future<String> installId();
}

/// [ReportStore] in shared preferences: a few kilobytes at most.
class PrefsReportStore implements ReportStore {
  static const _key = 'crashReports';
  static const _idKey = 'installId';

  @override
  Future<List<Map<String, Object?>>> load() async {
    final raw = (await SharedPreferences.getInstance()).getStringList(_key) ?? const [];
    return [
      for (final r in raw)
        if (_decode(r) case final Map<String, Object?> m) m,
    ];
  }

  static Map<String, Object?>? _decode(String r) {
    try {
      return (jsonDecode(r) as Map).cast<String, Object?>();
    } on Object {
      return null;
    }
  }

  @override
  Future<void> save(List<Map<String, Object?>> reports) async {
    final prefs = await SharedPreferences.getInstance();
    if (reports.isEmpty) {
      await prefs.remove(_key);
    } else {
      await prefs.setStringList(_key, [for (final r in reports) jsonEncode(r)]);
    }
  }

  @override
  Future<String> installId() async {
    final prefs = await SharedPreferences.getInstance();
    final had = prefs.getString(_idKey);
    if (had != null) return had;
    final id = newInstallId();
    await prefs.setString(_idKey, id);
    return id;
  }
}

/// A random UUID v4.
String newInstallId([Random? random]) {
  final r = random ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// Takes out what must never leave the phone in a report: web addresses
/// (photo URLs, signed links), email addresses, tokens and keys, ids. The
/// database scrubs again.
String scrubReport(String s) => s
    .replaceAll(RegExp(r'https?://\S+'), '<url>')
    .replaceAll(RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'), '<email>')
    .replaceAll(RegExp(r'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*'), '<jwt>')
    .replaceAll(RegExp(r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'),
        '<id>')
    // 32+ token characters with a digit among the first letters: keys and
    // hashes, not long Dart names.
    .replaceAll(RegExp(r'(?=[A-Za-z_-]*[0-9])[A-Za-z0-9+_=-]{32,}'), '<redacted>');

/// The same crash on another line count groups together: the kind and the
/// top frames, without frame numbers, lines and columns.
String crashFingerprint(String kind, String stack) {
  final frames = [
    for (final l in stack.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).take(4))
      l.replaceFirst(RegExp(r'^#\d+\s+'), '').replaceAll(RegExp(r':\d+(:\d+)?'), ''),
  ];
  return sha1.convert(utf8.encode('$kind|${frames.join('|')}')).toString();
}

/// "iOS 18.2 ..." or the like, cut short; `web` or `other` where unknown.
String osDescription() {
  if (kIsWeb) return 'web';
  try {
    final os = '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
    return os.length <= 40 ? os : os.substring(0, 40);
  } on Object {
    return 'other';
  }
}

/// Errors nobody caught, and failures the app only logged, sent to the
/// database's `app_errors` (M41) instead of a third-party crash SDK. Signed
/// in or not: each report is kept on the phone first (at most [maxKept]),
/// then sent, so one that happens offline, or just before the app is
/// killed, goes at the next launch. The same error goes once a run, at most
/// [perRun] a run; one that comes back while still waiting adds to its
/// count. Sending waits for [start] (Supabase up), and after a failed send
/// for [retryAfter]; [batch] go at a time.
///
/// Never throws: reporting can't cause the next error.
class CrashReporter {
  CrashReporter({
    required SendReport send,
    ReportStore? store,
    String? platform,
    String? os,
    this.version = kAppVersion,
    this.build = kAppBuild,
    this.perRun = 20,
    this.maxKept = 30,
    this.batch = 20,
    this.retryAfter = const Duration(minutes: 1),
    DateTime Function()? now,
  })  : _send = send,
        _store = store ?? PrefsReportStore(),
        _now = now ?? DateTime.now,
        platform = platform ?? platformName(defaultTargetPlatform),
        os = os ?? osDescription();

  final SendReport _send;
  final ReportStore _store;
  final DateTime Function() _now;
  final String platform;
  final String os;
  final String version;
  final String build;
  final int perRun;
  final int maxKept;
  final int batch;
  final Duration retryAfter;

  /// The screen showing (the route's pattern, such as `/dog/:dogId`, never
  /// an id); set by the app once its router is up.
  String? Function()? route;

  final _seen = <String>{};
  var _started = false;
  DateTime? _wait;
  Future<void> _last = Future.value();

  /// How many reports this run has taken.
  int get sent => _seen.length;

  /// One thing at a time on the stored list.
  Future<void> _serial(Future<void> Function() step) {
    final next = _last.then((_) => step()).catchError((Object _) {});
    _last = next;
    return next;
  }

  /// Sending may begin: sends what earlier launches left.
  Future<void> start() {
    _started = true;
    return flush();
  }

  /// Reports [error] from [origin] (a short name for where it happened). The
  /// future completes when the report is kept and, if it can be, sent.
  /// Without [stack], the caller's own is sent: reports group by their top
  /// frames.
  Future<void> report(Object error, StackTrace? stack,
      {required String origin, bool fatal = false}) async {
    try {
      final kind = _cap(error.runtimeType.toString(), 120);
      final lines = (stack ?? StackTrace.current).toString().split('\n');
      final trace = scrubReport(lines.take(30).join('\n'));
      final fingerprint = crashFingerprint(kind, trace);
      if (_seen.contains(fingerprint) || _seen.length >= perRun) return;
      _seen.add(fingerprint);
      String? where;
      try {
        where = route?.call();
      } on Object {
        where = null;
      }
      final entry = <String, Object?>{
        'p_kind': kind,
        'p_message': _cap(scrubReport(error.toString()), 1000),
        'p_stack': _cap(trace, 6000),
        'p_origin': _cap(origin, 40),
        'p_route': where == null ? null : _cap(scrubReport(where), 80),
        'p_app_version': _cap(version, 20),
        'p_build': _cap(build, 20),
        'p_platform': platform,
        'p_os': os,
        'p_install': await _store.installId(),
        'p_fingerprint': fingerprint,
        'p_fatal': fatal,
        'p_count': 1,
        'p_at': _now().toUtc().toIso8601String(),
      };
      await _serial(() async {
        final kept = await _store.load();
        final i = kept.indexWhere((r) => r['p_fingerprint'] == fingerprint);
        if (i >= 0) {
          final count = kept[i]['p_count'];
          kept[i]['p_count'] = min(1000, (count is int ? count : 1) + 1);
        } else {
          kept.add(entry);
          // The oldest go first: the newest says most about this build.
          if (kept.length > maxKept) kept.removeRange(0, kept.length - maxKept);
        }
        await _store.save(kept);
      });
      await flush();
    } on Object {
      // Dropped.
    }
  }

  /// Sends what is kept, oldest first, at most [batch] a flush. One that
  /// fails stops the flush and stays.
  Future<void> flush() => _serial(() async {
        final wait = _wait;
        if (!_started || (wait != null && _now().isBefore(wait))) return;
        var kept = await _store.load();
        for (final r in kept.take(batch).toList()) {
          try {
            await _send(r);
          } on Object {
            _wait = _now().add(retryAfter);
            return;
          }
          _wait = null;
          kept = [for (final k in kept) if (!_same(k, r)) k];
          await _store.save(kept);
        }
      });

  static bool _same(Map<String, Object?> a, Map<String, Object?> b) =>
      a['p_fingerprint'] == b['p_fingerprint'] && a['p_at'] == b['p_at'];

  static String platformName(TargetPlatform p) => switch (p) {
        TargetPlatform.iOS => 'ios',
        TargetPlatform.android => 'android',
        _ => 'other',
      };

  static String _cap(String s, int n) => s.length <= n ? s : s.substring(0, n);
}

/// The app's reporter; null until `main` sets one (Supabase release builds)
/// and in tests.
CrashReporter? crashReporter;

/// Logs a failure the app recovers from, and reports it. [where] is a short
/// name for the place (it becomes the report's origin), never a user id.
void reportFailure(String where, Object error, [StackTrace? stack]) {
  debugPrint('$where: $error');
  unawaited(crashReporter?.report(error, stack ?? StackTrace.current, origin: where));
}

/// Sends every error nobody caught to [reporter], keeping what each hook did
/// before (Flutter's own console dump of a framework error, any earlier
/// platform handler). `main` also runs the app in a guarded zone that
/// reports through [reportZoneError].
void installCrashHooks(CrashReporter reporter) {
  crashReporter = reporter;
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    previous?.call(details);
    if (!details.silent) {
      unawaited(reporter.report(details.exception, details.stack,
          origin: 'flutter', fatal: true));
    }
  };
  final before = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    final handled = before?.call(error, stack) ?? false;
    if (!handled) debugPrint('uncaught: $error');
    unawaited(reporter.report(error, stack, origin: 'uncaught', fatal: true));
    return true;
  };
}

/// For `runZonedGuarded` around the app: an error that escaped every other
/// handler.
void reportZoneError(Object error, StackTrace stack) {
  debugPrint('uncaught (zone): $error');
  unawaited(crashReporter?.report(error, stack, origin: 'zone', fatal: true));
}
