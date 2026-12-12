import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/errors/crash_reporter.dart';

void main() {
  late List<Map<String, Object?>> sent;
  var signedIn = true;

  CrashReporter reporter({int perRun = 20, bool failing = false}) => CrashReporter(
        send: (p) async {
          if (failing) throw StateError('offline');
          sent.add(p);
        },
        canSend: () => signedIn,
        platform: 'ios',
        build: '412',
        perRun: perRun,
      );

  setUp(() {
    sent = [];
    signedIn = true;
  });

  test('sends the RPC parameters, capped (M41)', () async {
    final r = reporter();
    await r.report(StateError('x' * 2000), StackTrace.current, origin: 'o' * 60);
    expect(sent, hasLength(1));
    final p = sent.single;
    expect(p['p_kind'], 'StateError');
    expect((p['p_message']! as String).length, 1000);
    expect((p['p_origin']! as String).length, 40);
    expect(p['p_app_version'], '412');
    expect(p['p_platform'], 'ios');
    expect(p['p_stack'], isNotEmpty);
  });

  test('the same error once a run', () async {
    final r = reporter();
    await r.report(StateError('a'), null, origin: 'flutter');
    await r.report(StateError('a'), null, origin: 'flutter');
    await r.report(StateError('b'), null, origin: 'flutter');
    await r.report(StateError('a'), null, origin: 'uncaught');
    expect(sent.map((p) => '${p['p_origin']} ${p['p_message']}'),
        ['flutter Bad state: a', 'flutter Bad state: b', 'uncaught Bad state: a']);
  });

  test('at most perRun reports a run', () async {
    final r = reporter(perRun: 3);
    for (var i = 0; i < 10; i++) {
      await r.report(StateError('$i'), null, origin: 'x');
    }
    expect(sent, hasLength(3));
  });

  test('signed out: not sent and not counted, so it goes once signed in', () async {
    final r = reporter(perRun: 1);
    signedIn = false;
    await r.report(StateError('a'), null, origin: 'x');
    await r.report(StateError('b'), null, origin: 'x');
    expect(sent, isEmpty);
    expect(r.sent, 0);
    signedIn = true;
    await r.report(StateError('a'), null, origin: 'x');
    expect(sent, hasLength(1));
  });

  test("no stack given: the caller's is sent, so reports group by place", () async {
    final r = reporter();
    await r.report(StateError('a'), null, origin: 'x');
    expect(sent.single['p_stack'], contains('crash_reporter_test.dart'));
  });

  test("a failed send is dropped, never thrown", () async {
    final r = reporter(failing: true);
    await expectLater(r.report(StateError('a'), null, origin: 'x'), completes);
  });

  test('platform names the database accepts', () {
    expect(CrashReporter.platformName(TargetPlatform.iOS), 'ios');
    expect(CrashReporter.platformName(TargetPlatform.android), 'android');
    expect(CrashReporter.platformName(TargetPlatform.macOS), 'other');
  });

  test('reportFailure logs and reports where it happened', () async {
    crashReporter = reporter();
    addTearDown(() => crashReporter = null);
    final logged = <String?>[];
    final old = debugPrint;
    debugPrint = (m, {wrapWidth}) => logged.add(m);
    addTearDown(() => debugPrint = old);
    reportFailure('push detach', StateError('gone'));
    await Future<void>.delayed(Duration.zero);
    expect(logged, ['push detach: Bad state: gone']);
    expect(sent.single['p_origin'], 'push detach');
  });
}
