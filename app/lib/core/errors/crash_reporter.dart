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
/// database scrubs, groups and caps what it keeps; this keeps a broken
/// screen from sending a report a frame: the same error goes once a run, at
/// most [perRun] reports a run. Nothing is sent, or counted, while
/// [canSend] says no (signed out), so the error still goes once signed in.
///
/// Never throws: a report that fails is dropped, so reporting can't cause
/// the next error.
class CrashReporter {
  CrashReporter({
    required SendReport send,
    bool Function()? canSend,
    String? platform,
    this.build = kAppBuild,
    this.perRun = 20,
  })  : _send = send,
        _canSend = canSend ?? (() => true),
        platform = platform ?? platformName(defaultTargetPlatform);

  final SendReport _send;
  final bool Function() _canSend;
  final String platform;
  final String build;
  final int perRun;

  final _seen = <String>{};

  /// How many reports this run has sent (or tried to).
  int get sent => _seen.length;

  /// Reports [error] from [origin] (a short name for where it happened). The
  /// future completes when the report is sent or dropped. Without [stack],
  /// the caller's own is sent: the database groups reports by their top
  /// frames.
  Future<void> report(Object error, StackTrace? stack, {required String origin}) async {
    final trace = stack ?? StackTrace.current;
    final kind = error.runtimeType.toString();
    final message = _cap(error.toString(), 1000);
    final key = '$origin|$kind|$message';
    if (_seen.contains(key) || _seen.length >= perRun) return;
    bool ready;
    try {
      ready = _canSend();
    } on Object {
      ready = false;
    }
    if (!ready) return;
    _seen.add(key);
    try {
      await _send({
        'p_kind': _cap(kind, 120),
        'p_message': message,
        'p_stack': _cap(trace.toString(), 6000),
        'p_origin': _cap(origin, 40),
        'p_app_version': _cap(build, 40),
        'p_platform': platform,
      });
    } on Object {
      // Dropped: offline, or the database's own cap.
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
  unawaited(crashReporter?.report(error, stack ?? StackTrace.current, origin: where));
}

/// Sends every error nobody caught to [reporter], keeping what each hook did
/// before (Flutter's own console dump of a framework error, any earlier
/// platform handler).
void installCrashHooks(CrashReporter reporter) {
  crashReporter = reporter;
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    previous?.call(details);
    if (!details.silent) {
      unawaited(reporter.report(details.exception, details.stack, origin: 'flutter'));
    }
  };
  final before = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    final handled = before?.call(error, stack) ?? false;
    if (!handled) debugPrint('uncaught: $error');
    unawaited(reporter.report(error, stack, origin: 'uncaught'));
    return true;
  };
}
