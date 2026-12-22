import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/errors/crash_reporter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Store implements ReportStore {
  List<Map<String, Object?>> kept = [];

  @override
  Future<List<Map<String, Object?>>> load() async => [for (final r in kept) {...r}];

  @override
  Future<void> save(List<Map<String, Object?>> reports) async => kept = reports;

  @override
  Future<String> installId() async => '00000000-0000-4000-8000-000000000001';
}

void main() {
  late List<Map<String, Object?>> calls;
  late _Store store;
  var offline = false;
  var now = DateTime.utc(2026, 12, 15, 10);

  List<Map<String, Object?>> sent() => calls;

  CrashReporter reporter({int perRun = 20, int maxKept = 30, bool start = true}) {
    final r = CrashReporter(
      send: (params) async {
        if (offline) throw StateError('offline');
        calls.add(params);
      },
      store: store,
      platform: 'ios',
      os: 'ios Version 18.2',
      version: '1.0.3',
      build: '412',
      perRun: perRun,
      maxKept: maxKept,
      now: () => now,
    );
    if (start) unawaited(r.start());
    return r;
  }

  setUp(() {
    calls = [];
    store = _Store();
    offline = false;
    now = DateTime.utc(2026, 12, 15, 10);
  });

  test('a report carries the build, the phone, the screen and a fingerprint', () async {
    final r = reporter()..route = () => '/dog/:dogId';
    await r.report(StateError('x'), StackTrace.fromString('#0 a (package:pawid/a.dart:1:2)'),
        origin: 'flutter', fatal: true);
    final s = sent().single;
    expect(s['p_kind'], 'StateError');
    expect(s['p_message'], 'Bad state: x');
    expect(s['p_origin'], 'flutter');
    expect(s['p_route'], '/dog/:dogId');
    expect(s['p_app_version'], '1.0.3');
    expect(s['p_build'], '412');
    expect(s['p_platform'], 'ios');
    expect(s['p_os'], 'ios Version 18.2');
    expect(s['p_install'], '00000000-0000-4000-8000-000000000001');
    expect(s['p_fingerprint'], hasLength(40));
    expect(s['p_fatal'], isTrue);
    expect(s['p_count'], 1);
    expect(s['p_at'], '2026-12-15T10:00:00.000Z');
    expect(store.kept, isEmpty);
  });

  test('never sends addresses, emails, tokens or ids', () async {
    final r = reporter();
    await r.report(
        Exception('GET https://x.supabase.co/storage/v1/object/dog-photos/a.jpg?token=abc '
            'for asha@example.com with eyJhbGciOi.eyJzdWIiOi.sig, '
            'uid 6f1c2d3e-1111-4222-8333-944455556666, key 0f9e8d7c6b5a4f3e2d1c0b9a8f7e6d5c4b3a2f1e'),
        null,
        origin: 'x');
    final m = sent().single['p_message']! as String;
    expect(m, isNot(contains('supabase.co')));
    expect(m, isNot(contains('asha')));
    expect(m, isNot(contains('eyJ')));
    expect(m, isNot(contains('6f1c2d3e')));
    expect(m, isNot(contains('0f9e8d7c6b5a')));
    expect(m, contains('<url>'));
    expect(m, contains('<email>'));
    expect(scrubReport('Key (username)=(asha_k) already exists.'),
        'Key (username)=(<value>) already exists.');
    expect(scrubReport('call +91 98765 43210 now'), 'call <number> now');
    expect(
        scrubReport('violates check constraint "x", details: Failing row contains (u1, Asha (Kolkata), 3).'),
        'violates check constraint "x", details: Failing row contains (<row>).');
    expect(scrubReport('t=abc+defghijklmnopqrstuvwxyz1234567'), contains('<redacted>'));
    // File paths and lines in stacks stay readable.
    const frame = '#0 f (package:pawid/l10n/app_localizations_en.dart:12:5)';
    expect(scrubReport(frame), frame);
  });

  test('the same error once a run; at most perRun a run', () async {
    final r = reporter(perRun: 2);
    final at = StackTrace.fromString('#0 a (package:pawid/a.dart:1:2)');
    await r.report(StateError('x'), at, origin: 'o');
    await r.report(StateError('x'), at, origin: 'o');
    await r.report(ArgumentError('y'), at, origin: 'o');
    await r.report(const FormatException('z'), at, origin: 'o');
    expect(sent(), hasLength(2));
  });

  test('the same crash on another line groups under one fingerprint', () {
    final a = crashFingerprint('E', '#0 f (package:pawid/a.dart:10:2)\n#1 g (package:pawid/b.dart:5:1)');
    final b = crashFingerprint('E', '#0 f (package:pawid/a.dart:12:7)\n#1 g (package:pawid/b.dart:9:3)');
    final c = crashFingerprint('E', '#0 h (package:pawid/a.dart:10:2)');
    expect(a, b);
    expect(a, isNot(c));
    // Reported from two places, or with no frames and other messages: apart.
    final s = '#0 reportFailure (package:pawid/core/errors/crash_reporter.dart:9:1)';
    expect(crashFingerprint('E', s, origin: 'save dog'),
        isNot(crashFingerprint('E', s, origin: 'delete photo')));
    expect(crashFingerprint('E', '', message: 'a'), isNot(crashFingerprint('E', '', message: 'b')));
  });

  test('offline: kept on the phone, capped, then sent at the next launch', () async {
    offline = true;
    final first = reporter(maxKept: 3);
    for (var i = 0; i < 5; i++) {
      await first.report(StateError('e$i'), StackTrace.fromString('#0 f$i (package:pawid/a.dart:1:1)'),
          origin: 'o');
    }
    expect(calls, isEmpty);
    expect([for (final r in store.kept) r['p_message']], ['Bad state: e2', 'Bad state: e3', 'Bad state: e4']);

    offline = false;
    final next = reporter(start: false);
    await next.start();
    expect(sent(), hasLength(3));
    expect(store.kept, isEmpty);
  });

  test('before start (Supabase not up) nothing is sent, and it waits', () async {
    final r = reporter(start: false);
    await r.report(StateError('early'), null, origin: 'o');
    expect(calls, isEmpty);
    expect(store.kept, hasLength(1));
    await r.start();
    expect(sent().single['p_message'], 'Bad state: early');
  });

  test('a crash that repeats while waiting adds to its count', () async {
    offline = true;
    final at = StackTrace.fromString('#0 f (package:pawid/a.dart:1:1)');
    await reporter().report(StateError('x'), at, origin: 'o');
    await reporter().report(StateError('x'), at, origin: 'o'); // the next launch
    expect(store.kept.single['p_count'], 2);
  });

  test('after a failed send it waits before trying again', () async {
    offline = true;
    final r = reporter();
    await r.report(StateError('a'), null, origin: 'o');
    offline = false;
    await r.report(StateError('b'), StackTrace.fromString('#0 b (package:pawid/b.dart:1:1)'), origin: 'o');
    expect(calls, isEmpty);
    now = now.add(const Duration(minutes: 2));
    await r.flush();
    expect(sent(), hasLength(2));
  });

  test('a flush sends at most 20; the rest go at the next', () async {
    offline = true;
    final r = reporter(perRun: 30);
    for (var i = 0; i < 25; i++) {
      await r.report(StateError('e$i'), StackTrace.fromString('#0 f$i (package:pawid/a.dart:1:1)'),
          origin: 'o');
    }
    offline = false;
    now = now.add(const Duration(minutes: 2));
    await r.flush();
    expect(calls, hasLength(20));
    expect(store.kept, hasLength(5));
    await r.flush();
    expect(calls, hasLength(25));
  });

  test('a failed send is kept, never thrown', () async {
    offline = true;
    await expectLater(reporter().report(StateError('x'), null, origin: 'o'), completes);
    expect(store.kept, hasLength(1));
  });

  test('iOS "No active stream to cancel" is not reported; other errors are', () {
    FlutterErrorDetails of(Object e) => FlutterErrorDetails(
        exception: e,
        library: 'services library',
        context: ErrorDescription(
            'while de-activating platform stream on channel x'));
    expect(
        isHarmlessFlutterError(of(PlatformException(
            code: 'error', message: 'No active stream to cancel'))),
        isTrue);
    expect(
        isHarmlessFlutterError(
            of(PlatformException(code: 'error', message: 'camera failed'))),
        isFalse);
    expect(isHarmlessFlutterError(of(StateError('No active stream to cancel'))),
        isFalse);
  });

  test('setAppInfo updates version and build and ignores blanks', () async {
    final r = reporter()
      ..setAppInfo(version: '1.2.3', build: '4631')
      ..setAppInfo(version: '', build: '');
    await r.report(StateError('x'), null, origin: 'o');
    final s = sent().single;
    expect(s['p_app_version'], '1.2.3');
    expect(s['p_build'], '4631');
  });

  test('platform names the database accepts', () {
    expect(CrashReporter.platformName(TargetPlatform.iOS), 'ios');
    expect(CrashReporter.platformName(TargetPlatform.android), 'android');
    expect(CrashReporter.platformName(TargetPlatform.linux), 'other');
  });

  test('install ids are random UUID v4s, kept across launches', () async {
    final id = newInstallId(Random(1));
    expect(id, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    SharedPreferences.setMockInitialValues({});
    final prefs = PrefsReportStore();
    final first = await prefs.installId();
    expect(await prefs.installId(), first);
    await prefs.save([{'p_kind': 'E', 'p_count': 1}]);
    expect(await prefs.load(), [{'p_kind': 'E', 'p_count': 1}]);
  });

  test('reportFailure logs and reports where it happened', () async {
    crashReporter = reporter();
    addTearDown(() => crashReporter = null);
    final logged = <String?>[];
    final old = debugPrint;
    debugPrint = (m, {wrapWidth}) => logged.add(m);
    addTearDown(() => debugPrint = old);
    reportFailure('push detach', StateError('gone'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(logged, ['push detach: Bad state: gone']);
    expect(sent().single['p_origin'], 'push detach');
    expect(sent().single['p_fatal'], isFalse);
  });

  test('one the server always refuses is dropped after 3 launches, not blocking the rest', () async {
    final refused = <String>{};
    CrashReporter launch() => CrashReporter(
          send: (params) async {
            if (refused.contains(params['p_message'])) throw StateError('refused');
            calls.add(params);
          },
          store: store,
          now: () => now,
        );
    refused.add('Bad state: bad');
    await launch().start();
    final first = launch();
    unawaited(first.start());
    await first.report(StateError('bad'), null, origin: 'o');
    await first.report(StateError('good'), StackTrace.fromString('#0 g (package:pawid/g.dart:1:1)'),
        origin: 'o');
    expect(calls, isEmpty);
    expect(store.kept, hasLength(2));
    for (var i = 0; i < 3; i++) {
      await launch().start();
    }
    expect([for (final c in calls) c['p_message']], ['Bad state: good']);
    expect(store.kept, isEmpty);
    expect(calls.single.containsKey('tries'), isFalse);
  });
}
