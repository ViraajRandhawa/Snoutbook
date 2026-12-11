import 'dart:async';

import 'package:flutter/foundation.dart';

/// Sends one error report: the `log_app_error` RPC's parameters.
typedef SendReport = Future<void> Function(Map<String, Object?> params);

/// The build this is: CI's build number (`--dart-define=APP_BUILD`, else the
/// number Flutter defines from `--build-number`), `dev` for a local build.
const String kAppBuild = String.fromEnvironment('APP_BUILD',
    defaultValue: String.fromEnvironment('FLUTTER_BUILD_NUMBER', defaultValue: 'dev'));

/// Errors nobody caught, and failures the app only logged, sent to the
/// database's `app_errors` (M41) instead of a third-party crash SDK. The
/// database scrubs and caps what it keeps; this keeps a broken screen from
/// sending a report a frame: the same error goes once a run, at most
/// [perRun] reports a run, none within [gap] of the last.
///
/// Never throws: a report that fails is dropped, so reporting can't cause
/// the next error.
class CrashReporter {
  CrashReporter({
    required SendReport send,
    String? platform,
    this.build = kAppBuild,
    this.perRun = 20,
    this.gap = const Duration(seconds: 2),
    DateTime Function()? now,
  })  : _send = send,
        platform = platform ?? platformName(defaultTargetPlatform),
        _now = now ?? DateTime.now;

  final SendReport _send;
  final String platform;
  final String build;
  final int perRun;
  final Duration gap;
  final DateTime Function() _now;

  final _seen = <String>{};
  DateTime? _last;

  /// How many reports this run has sent (or tried to).
  int get sent => _seen.length;

  /// Reports [error] from [origin] (a short name for where it happened). The
  /// future completes when the report is sent or dropped.
  Future<void> report(Object error, StackTrace? stack, {required String origin}) async {
    final kind = error.runtimeType.toString();
    final message = _cap(error.toString(), 1000);
    final key = '$origin|$kind|$message';
    final now = _now();
    if (_seen.contains(key) || _seen.length >= perRun) return;
    if (_last case final last? when now.difference(last) < gap) return;
    _seen.add(key);
    _last = now;
    try {
      await _send({
        'p_kind': _cap(kind, 120),
        'p_message': message,
        'p_stack': _cap(stack?.toString() ?? '', 6000),
        'p_origin': _cap(origin, 40),
        'p_app_version': _cap(build, 40),
        'p_platform': platform,
      });
    } on Object {
      // Dropped: offline, signed out, or the database's own cap.
    }
  }

  static String platformName(TargetPlatform p) => switch (p) {
        TargetPlatform.iOS => 'ios',
        TargetPlatform.android => 'android',
        _ => 'other',
      };

  static String _cap(String s, int n) => s.length <= n ? s : s.substring(0, n);
}

/// The app's reporter; null until `main` sets one (Supabase builds only)
/// and in tests.
CrashReporter? crashReporter;

/// Logs a failure the app recovers from, and reports it. [where] is a short
/// name for the place (it becomes the report's origin), never a user id.
void reportFailure(String where, Object error, [StackTrace? stack]) {
  debugPrint('$where: $error');
  unawaited(crashReporter?.report(error, stack, origin: where));
}

/// Sends every error nobody caught to [reporter], keeping what each hook did
/// before (Flutter's own console dump of a framework error).
void installCrashHooks(CrashReporter reporter) {
  crashReporter = reporter;
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    previous?.call(details);
    if (!details.silent) {
      unawaited(reporter.report(details.exception, details.stack, origin: 'flutter'));
    }
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('uncaught: $error');
    unawaited(reporter.report(error, stack, origin: 'uncaught'));
    return true;
  };
}
