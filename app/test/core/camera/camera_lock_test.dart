import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/camera/camera_session.dart';

void main() {
  tearDown(() async {
    await CameraLock.run(CameraLock.releaseCurrent);
  });

  test('jobs run one at a time in FIFO order even after an error', () async {
    final events = <String>[];
    final first = Completer<void>();

    final a = CameraLock.run(() async {
      events.add('a-start');
      await first.future;
      events.add('a-fail');
      throw StateError('boom');
    });
    final b = CameraLock.run(() async {
      events.add('b-start');
      events.add('b-end');
    });

    await Future<void>.delayed(Duration.zero);
    expect(events, ['a-start']);

    first.complete();
    await expectLater(a, throwsStateError);
    await b;
    expect(events, ['a-start', 'a-fail', 'b-start', 'b-end']);
  });

  test('an incoming session releases the current holder before claiming',
      () async {
    final events = <String>[];
    final first = Object();
    final second = Object();
    final evictGate = Completer<void>();

    await CameraLock.run(() async {
      CameraLock.claim(first, () async {
        events.add('first-evict-start');
        await evictGate.future;
        events.add('first-evict-end');
      });
      expect(CameraLock.isHolder(first), isTrue);
    });

    final startSecond = CameraLock.run(() async {
      events.add('second-release-current');
      await CameraLock.releaseCurrent();
      events.add('second-claim');
      CameraLock.claim(second, () async {
        events.add('second-evict');
      });
    });

    await Future<void>.delayed(Duration.zero);
    expect(events, ['second-release-current', 'first-evict-start']);
    expect(CameraLock.hasHolder, isFalse);

    evictGate.complete();
    await startSecond;
    expect(events, [
      'second-release-current',
      'first-evict-start',
      'first-evict-end',
      'second-claim',
    ]);
    expect(CameraLock.isHolder(first), isFalse);
    expect(CameraLock.isHolder(second), isTrue);
  });

  test('late release of an evicted holder does not disturb the new holder',
      () async {
    var firstEvicts = 0;
    var secondEvicts = 0;
    final first = Object();
    final second = Object();

    await CameraLock.run(() async {
      CameraLock.claim(first, () async {
        firstEvicts++;
      });
    });

    // Incoming session evicts first and claims the lens before first.dispose().
    await CameraLock.run(() async {
      await CameraLock.releaseCurrent();
      CameraLock.claim(second, () async {
        secondEvicts++;
      });
    });

    // First session's delayed dispose() runs afterwards.
    await CameraLock.run(() async {
      expect(CameraLock.isHolder(first), isFalse);
      await CameraLock.release(first);
    });

    expect(firstEvicts, 1);
    expect(secondEvicts, 0);
    expect(CameraLock.isHolder(second), isTrue);
  });

  test('a teardown holding the lock blocks the next start until disposed',
      () async {
    final events = <String>[];
    final token = Object();
    final frameDone = Completer<void>();

    await CameraLock.run(() async {
      CameraLock.claim(token, () async {
        events.add('dispose');
      });
    });

    // Models _teardown(): waits for the preview-drop frame *inside* CameraLock.
    final teardown = CameraLock.run(() async {
      if (!CameraLock.isHolder(token)) return;
      events.add('wait-frame');
      await frameDone.future;
      await CameraLock.release(token);
    });

    // Models openDogCamera() pushed in the same turn, before the frame finishes.
    final nextStart = CameraLock.run(() async {
      await CameraLock.releaseCurrent();
      events.add('next-initialize');
    });

    await Future<void>.delayed(Duration.zero);
    expect(events, ['wait-frame']);

    frameDone.complete();
    await Future.wait([teardown, nextStart]);
    expect(events, ['wait-frame', 'dispose', 'next-initialize']);
  });

  test('a failing evict clears holder state and keeps the lock usable',
      () async {
    final first = Object();
    final second = Object();

    await CameraLock.run(() async {
      CameraLock.claim(first, () async {
        throw StateError('evict failed');
      });
    });

    await expectLater(
      CameraLock.run(CameraLock.releaseCurrent),
      throwsStateError,
    );
    expect(CameraLock.hasHolder, isFalse);

    await CameraLock.run(() async {
      CameraLock.claim(second, () async {});
    });
    expect(CameraLock.isHolder(second), isTrue);
  });
}
