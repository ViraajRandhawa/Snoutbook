import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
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
    // Postgres puts the row's values in its errors: `Key (username)=(asha)`.
    .replaceAll(RegExp(r'\)=\([^)]*\)'), ')=(<value>)')
    // ... and the whole row a check refused: `Failing row contains (...)`.
    .replaceAll(RegExp(r'Failing row contains \(.*\)'), 'Failing row contains (<row>)')
    .replaceAll(RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'), '<email>')
    .replaceAll(RegExp(r'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*'), '<jwt>')
    .replaceAll(RegExp(r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'),
        '<id>')
    // Phone numbers: 10 to 14 digits, spaced or not.
    .replaceAll(RegExp(r'(?<![\w:])\+?\d(?:[ -]?\d){9,13}(?![\w:])'), '<number>')
    // 24+ token characters with a digit anywhere: keys and hashes, not long
    // Dart names. A '/' ends a run, so file paths in stacks stay.
    .replaceAll(RegExp(r'(?=[A-Za-z0-9+_=-]*[0-9])[A-Za-z0-9+_=-]{24,}'), '<redacted>')
    // Base64 with '/' in it: 40+ characters.
    .replaceAll(RegExp(r'(?=[A-Za-z0-9+/=]*[0-9])(?=[A-Za-z0-9+/=]*[+=])[A-Za-z0-9+/=]{40,}'), '<redacted>');

/// The same crash on another line count groups together: where it was
/// reported, the kind and the top 4 frames (the reporter's own left out),
/// without frame numbers, lines and columns. With no frames, the message
/// stands in.
String crashFingerprint(String kind, String stack, {String origin = '', String message = ''}) {
  final frames = [
    for (final l in stack
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !l.contains('crash_reporter.dart'))
        .take(4))
      l.replaceFirst(RegExp(r'^#\d+\s+'), '').replaceAll(RegExp(r':\d+(:\d+)?'), ''),
  ];
  final where = frames.isEmpty ? (message.length <= 200 ? message : message.substring(0, 200)) : frames.join('|');
  return sha1.convert(utf8.encode('$origin|$kind|$where')).toString();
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
    required this._send,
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
  })  : _store = store ?? PrefsReportStore(),
        _now = now ?? DateTime.now,
        platform = platform ?? platformName(defaultTargetPlatform),
        os = os ?? osDescription();

  final SendReport _send;
  final ReportStore _store;
  final DateTime Function() _now;
  final String platform;
  final String os;
  String version;
  String build;
  final int perRun;

  /// Replaces [version] / [build] from runtime platform metadata (for example
  /// `PackageInfo.fromPlatform()`) when non-empty.
  void setAppInfo({String? version, String? build}) {
    if (version != null && version.isNotEmpty) this.version = version;
    if (build != null && build.isNotEmpty) this.build = build;
  }
  final int maxKept;
  final int batch;
  final Duration retryAfter;

  /// The screen showing (the route's pattern, such as `/dog/:dogId`, never
  /// an id); set by the app once its router is up.
  String? Function()? route;

  final _seen = <String>{};
  final _tried = <String>{};
  var _started = false;
  DateTime? _wait;
  Timer? _retry;
  var _backoff = Duration.zero;

  /// A report that has failed at this many launches is dropped, so one the
  /// server always refuses can't hold up the rest.
  static const maxTries = 3;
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
      final message = _cap(scrubReport(error.toString()), 1000);
      final fingerprint = crashFingerprint(kind, trace, origin: origin, message: message);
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
        'p_message': message,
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
            await _send({
              for (final e in r.entries)
                if (e.key.startsWith('p_')) e.key: e.value,
            });
          } on Object {
            // Counted once a launch: offline all day is one try.
            final key = '${r['p_fingerprint']}|${r['p_at']}';
            if (_tried.add(key)) {
              final had = r['tries'];
              r['tries'] = (had is int ? had : 0) + 1;
            }
            final tries = r['tries'];
            kept = [
              for (final k in kept)
                if (!_same(k, r)) k else if (tries is int && tries < maxTries) r,
            ];
            await _store.save(kept);
            if (kept.contains(r)) {
              _backoff = _backoff == Duration.zero
                  ? retryAfter
                  : (_backoff * 2 > const Duration(minutes: 30) ? const Duration(minutes: 30) : _backoff * 2);
              _wait = _now().add(_backoff);
              _retry?.cancel();
              _retry = Timer(_backoff, () => unawaited(flush()));
              return;
            }
            continue;
          }
          _wait = null;
          _backoff = Duration.zero;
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

/// An error Flutter reports that is nothing to fix and only noise in
/// app_errors: iOS cancelling an event channel stream the plugin's native
/// side already closed (the camera's frame stream when the camera goes),
/// `PlatformException(error, No active stream to cancel)`. The services
/// library catches it itself, so no call site can guard it (12-16).
@visibleForTesting
bool isHarmlessFlutterError(FlutterErrorDetails details) =>
    details.exception is PlatformException &&
    (details.exception as PlatformException).message ==
        'No active stream to cancel';

/// Sends every error nobody caught to [reporter], keeping what each hook did
/// before (Flutter's own console dump of a framework error, any earlier
/// platform handler). `main` also runs the app in a guarded zone that
/// reports through [reportZoneError].
void installCrashHooks(CrashReporter reporter) {
  crashReporter = reporter;
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    previous?.call(details);
    if (!details.silent && !isHarmlessFlutterError(details)) {
      // The framework carries on after these (an overflow, a failed image,
      // a build error shows its error box): not fatal.
      unawaited(reporter.report(details.exception, details.stack, origin: 'flutter'));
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
