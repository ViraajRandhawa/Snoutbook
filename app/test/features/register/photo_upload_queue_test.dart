import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/dogs/draft_photos.dart';
import 'package:pawid/features/register/application/photo_upload_queue.dart';

/// A draft store whose every write waits until the test answers it.
class _Store implements DraftPhotoStore {
  final calls = <({String photoId, Completer<void> reply})>[];
  final deleted = <String>[];

  /// While set, every delete fails (bad Wi-Fi), as if it never landed.
  Object? deleteError;
  bool dogThere = false;
  Object? existsError;
  var _n = 0;

  @override
  String newDraftPhotoId(String dogId) => 'p${++_n}';

  @override
  Future<void> uploadDraftPhoto(String dogId, String photoId, Uint8List bytes,
      {required String uploadedBy}) {
    final reply = Completer<void>();
    calls.add((photoId: photoId, reply: reply));
    return reply.future;
  }

  @override
  Future<void> deleteDraftPhoto(String dogId, String photoId) async {
    if (deleteError != null) throw deleteError!;
    deleted.add('$dogId/$photoId');
  }

  @override
  Future<bool> dogExists(String dogId) async {
    if (existsError != null) throw existsError!;
    return dogThere;
  }

  void ok([int i = -1]) => calls[i < 0 ? calls.length - 1 : i].reply.complete();

  /// Answers the first [n] uploads yes, each once the queue has sent it (it
  /// sends one at a time).
  Future<void> okInTurn(int n) async {
    for (var i = 0; i < n; i++) {
      await _settle();
      ok(i);
    }
  }
  void refuse([int i = -1]) => calls[i < 0 ? calls.length - 1 : i]
      .reply
      .completeError(StateError('permission-denied'));
}

Uint8List _photo(int n) => Uint8List.fromList([n, n, n]);

/// Lets queued microtasks and zero-length timers run.
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _Store store;
  late PhotoUploadQueue queue;

  setUp(() {
    store = _Store();
    queue = PhotoUploadQueue(store, backoff: (_) => Duration.zero);
  });
  tearDown(() => queue.dispose());

  test('a picked photo is sent at once and marked done when it lands',
      () async {
    final a = _photo(1);
    var ticks = 0;
    final sub = queue.changes.listen((_) => ticks++);
    queue.start('dog', a, uploadedBy: 'me');
    expect(store.calls, hasLength(1));
    expect(queue.statusOf(a), PhotoUploadStatus.uploading);
    store.ok();
    await _settle();
    expect(queue.statusOf(a), PhotoUploadStatus.done);
    expect(ticks, greaterThanOrEqualTo(2));
    await sub.cancel();
  });

  test('the same photo again is not sent twice', () {
    final a = _photo(1);
    queue
      ..start('dog', a, uploadedBy: 'me')
      ..start('dog', a, uploadedBy: 'me');
    expect(store.calls, hasLength(1));
  });

  test('photos are known by identity: equal bytes picked twice are two photos',
      () async {
    queue
      ..start('dog', _photo(1), uploadedBy: 'me')
      ..start('dog', _photo(1), uploadedBy: 'me');
    await store.okInTurn(2);
    expect(store.calls.map((c) => c.photoId), ['p1', 'p2']);
  });

  test('Add stops waiting for a photo that never answers (H2)', () async {
    final q = PhotoUploadQueue(store,
        backoff: (_) => Duration.zero,
        settleLimit: const Duration(milliseconds: 20));
    addTearDown(q.dispose);
    final photo = _photo(1);
    q.start('dog', photo, uploadedBy: 'me');
    await _settle();
    await expectLater(q.settle('dog', [photo]), throwsA(isA<TimeoutException>()));
    // The photo is still on its way; a second Add waits for it again.
    store.ok();
    expect(await q.settle('dog', [photo]), ['p1']);
  });

  // These two use testWidgets for its fake clock: on a real one, a slow machine
  // could run past the limit too soon.
  testWidgets('photos that keep landing never trip the limit, however long in all',
      (tester) async {
    final q = PhotoUploadQueue(store,
        backoff: (_) => Duration.zero,
        settleLimit: const Duration(seconds: 60));
    addTearDown(q.dispose);
    final photos = [for (var i = 1; i <= 3; i++) _photo(i)];
    for (final p in photos) {
      q.start('dog', p, uploadedBy: 'me');
    }
    await tester.pump();
    List<String?>? ids;
    Object? error;
    unawaited(q.settle('dog', photos).then<void>((v) => ids = v,
        onError: (Object e) => error = e));
    // 3 × 40 s is past the 60 s limit in all, but no gap is.
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 40));
      expect(error, isNull);
      store.ok(i);
      await tester.pump();
    }
    expect(ids, ['p1', 'p2', 'p3']);
  });

  testWidgets('an upload that never answers lets the next photo go after turnLimit',
      (tester) async {
    const limit = Duration(seconds: 20);
    const tick = Duration(milliseconds: 1);
    final q = PhotoUploadQueue(store,
        backoff: (_) => Duration.zero, turnLimit: limit);
    addTearDown(q.dispose);
    q
      ..start('dog', _photo(1), uploadedBy: 'me')
      ..start('dog', _photo(2), uploadedBy: 'me');
    await tester.pump(limit - tick);
    expect(store.calls.map((c) => c.photoId), ['p1']);
    await tester.pump(tick);
    expect(store.calls.map((c) => c.photoId), ['p1', 'p2']);
    // The second photo's own limit runs out too, so no timer is left.
    await tester.pump(limit);
  });

  test('photos go one at a time: the next is sent when the last is answered',
      () async {
    final a = _photo(1), b = _photo(2), c = _photo(3);
    queue
      ..start('dog', a, uploadedBy: 'me')
      ..start('dog', b, uploadedBy: 'me')
      ..start('dog', c, uploadedBy: 'me');
    await _settle();
    expect(store.calls, hasLength(1));
    store.refuse(0); // an answer either way frees the line
    await _settle();
    expect(store.calls.map((c) => c.photoId), ['p1', 'p2']);
    queue.remove('dog', c); // removed while waiting: never sent
    store.ok(1);
    await _settle();
    expect(store.calls.map((c) => c.photoId), ['p1', 'p2', 'p1']);
    store.ok(2);
    await _settle();
    expect(store.deleted, isEmpty); // c was never sent
    expect(queue.statusOf(a), PhotoUploadStatus.done);
    expect(queue.statusOf(b), PhotoUploadStatus.done);
  });

  test('removing a photo on its way deletes it, and its reply changes nothing',
      () async {
    final a = _photo(1);
    queue.start('dog', a, uploadedBy: 'me');
    queue.remove('dog', a);
    await _settle();
    expect(store.deleted, ['dog/p1']);
    expect(queue.statusOf(a), isNull);
    store.ok();
    await _settle();
    expect(queue.statusOf(a), isNull);
  });

  test('replacing a photo deletes the old one and sends the new one', () async {
    final a = _photo(1), b = _photo(2);
    queue.start('dog', a, uploadedBy: 'me');
    store.ok();
    await _settle();
    queue
      ..remove('dog', a)
      ..start('dog', b, uploadedBy: 'me');
    await _settle();
    expect(store.deleted, ['dog/p1']);
    expect(store.calls.map((c) => c.photoId), ['p1', 'p2']);
    store.ok();
    // Register sends only the new photo, never the deleted one.
    expect(await queue.settle('dog', [b]), ['p2']);
  });

  test('a refused write is tried again under the same id, then lands',
      () async {
    final a = _photo(1);
    queue.start('dog', a, uploadedBy: 'me');
    store.refuse();
    await _settle();
    expect(store.calls, hasLength(2));
    expect(store.calls.map((c) => c.photoId).toSet(), {'p1'});
    store.ok();
    await _settle();
    expect(queue.statusOf(a), PhotoUploadStatus.done);
  });

  test('a refused write waits out a pause before the next try', () async {
    final pauses = <int>[];
    final q = PhotoUploadQueue(store, backoff: (n) {
      pauses.add(n);
      return const Duration(hours: 1);
    });
    addTearDown(q.dispose);
    final a = _photo(1);
    q.start('dog', a, uploadedBy: 'me');
    store.refuse();
    await _settle();
    expect(pauses, [1]); // the pause for the first failure
    expect(q.statusOf(a), PhotoUploadStatus.retrying);
    expect(store.calls, hasLength(1)); // waiting it out
  });

  test('a removed photo whose delete was lost is a stray Register deletes',
      () async {
    store.deleteError = StateError('unavailable');
    final a = _photo(1), b = _photo(2), c = _photo(3);
    queue
      ..start('dog', a, uploadedBy: 'me')
      ..start('dog', b, uploadedBy: 'me')
      ..start('dog', c, uploadedBy: 'me');
    await store.okInTurn(3);
    await _settle();
    queue.remove('dog', a);
    await _settle();
    expect(store.deleted, isEmpty);
    final kept = await queue.settle('dog', [b, c]);
    expect(kept, ['p2', 'p3']);
    expect(queue.strays('dog', kept), ['p1']);
    queue.registered('dog');
    expect(queue.strays('dog', const []), isEmpty);
  });

  test('a removed photo whose delete landed is no stray', () async {
    final a = _photo(1), b = _photo(2);
    queue
      ..start('dog', a, uploadedBy: 'me')
      ..start('dog', b, uploadedBy: 'me');
    await store.okInTurn(2);
    await _settle();
    queue.remove('dog', a);
    await _settle();
    expect(store.deleted, ['dog/p1']);
    expect(queue.strays('dog', await queue.settle('dog', [b])), isEmpty);
  });

  test('a photo that gave up is a stray too: Register writes it anew',
      () async {
    final a = _photo(1);
    queue.start('dog', a, uploadedBy: 'me');
    final settling = queue.settle('dog', [a]);
    store.refuse();
    final kept = await settling;
    expect(kept, [null]);
    expect(queue.strays('dog', kept), ['p1']);
  });

  test('strays are per dog, and leaving forgets them', () async {
    store.deleteError = StateError('unavailable');
    final a = _photo(1);
    queue.start('one', a, uploadedBy: 'me');
    store.ok();
    await _settle();
    queue.remove('one', a);
    await _settle();
    expect(queue.strays('two', const []), isEmpty);
    expect(queue.strays('one', const []), ['p1']);
    await queue.discardDraft('one');
    expect(queue.strays('one', const []), isEmpty);
  });

  test('after maxAttempts it gives up: Register writes that photo', () async {
    final q = PhotoUploadQueue(store,
        maxAttempts: 2, backoff: (_) => Duration.zero);
    addTearDown(q.dispose);
    final a = _photo(1);
    q.start('dog', a, uploadedBy: 'me');
    store.refuse();
    await _settle();
    store.refuse();
    await _settle();
    expect(store.calls, hasLength(2));
    expect(q.statusOf(a), PhotoUploadStatus.failed);
    expect(await q.settle('dog', [a]), [null]);
  });

  test('Register after every photo landed does not wait', () async {
    final a = _photo(1), b = _photo(2);
    queue
      ..start('dog', a, uploadedBy: 'me')
      ..start('dog', b, uploadedBy: 'me');
    await store.okInTurn(2);
    await _settle();
    final counts = <int>[];
    expect(await queue.settle('dog', [a, b], onUploaded: counts.add),
        ['p1', 'p2']);
    expect(counts, [1, 2]);
  });

  test('Register while photos are on their way waits for them', () async {
    final a = _photo(1), b = _photo(2);
    queue
      ..start('dog', a, uploadedBy: 'me')
      ..start('dog', b, uploadedBy: 'me');
    store.ok(0);
    var done = false;
    final ids = queue.settle('dog', [a, b]).whenComplete(() => done = true);
    await _settle();
    expect(done, isFalse);
    store.ok(1);
    expect(await ids, ['p1', 'p2']);
  });

  test('Register tries a waiting photo at once, and once only', () async {
    final q = PhotoUploadQueue(store, backoff: (_) => const Duration(hours: 1));
    addTearDown(q.dispose);
    final a = _photo(1);
    q.start('dog', a, uploadedBy: 'me');
    store.refuse();
    await _settle();
    expect(q.statusOf(a), PhotoUploadStatus.retrying);
    final ids = q.settle('dog', [a]);
    await _settle();
    expect(store.calls, hasLength(2)); // no hour-long pause
    store.refuse();
    expect(await ids, [null]); // the person is watching: Register writes it
    expect(store.calls, hasLength(2));
  });

  test('a photo the queue never saw is written by Register', () async {
    final a = _photo(1);
    expect(await queue.settle('other', [a]), [null]);
  });

  test('leaving the wizard deletes what was sent', () async {
    final a = _photo(1), b = _photo(2);
    queue
      ..start('dog', a, uploadedBy: 'me')
      ..start('dog', b, uploadedBy: 'me');
    store.ok(0);
    await _settle();
    await queue.discardDraft('dog');
    await _settle();
    expect(store.deleted, unorderedEquals(['dog/p1', 'dog/p2']));
    expect(queue.statusOf(a), isNull);
  });

  test('leaving after a Register whose reply was lost keeps a saved dog',
      () async {
    final a = _photo(1);
    queue.start('dog', a, uploadedBy: 'me');
    store.ok();
    await queue.settle('dog', [a]);
    queue.registerEnded('dog');
    store.dogThere = true;
    await queue.discardDraft('dog');
    await _settle();
    expect(store.deleted, isEmpty);
  });

  test('leaving after a failed Register, unable to tell, deletes nothing',
      () async {
    final a = _photo(1);
    queue.start('dog', a, uploadedBy: 'me');
    store.ok();
    await queue.settle('dog', [a]);
    queue.registerEnded('dog');
    store.existsError = StateError('offline');
    await queue.discardDraft('dog');
    await _settle();
    expect(store.deleted, isEmpty); // the upkeep job's, after a day
  });

  test('leaving after a failed Register with no dog deletes', () async {
    final a = _photo(1);
    queue.start('dog', a, uploadedBy: 'me');
    store.ok();
    await queue.settle('dog', [a]);
    queue.registerEnded('dog');
    await queue.discardDraft('dog');
    await _settle();
    expect(store.deleted, ['dog/p1']);
  });

  test('leaving while Register runs changes nothing until it ends (sb35, H5)',
      () async {
    // Build 3331: Add waited on a photo that never landed, the person left,
    // and the leave deleted the photos the running Register then sent
    // (register_dog: "photo ... was not uploaded").
    final a = _photo(1), b = _photo(2);
    queue
      ..start('dog', a, uploadedBy: 'me')
      ..start('dog', b, uploadedBy: 'me');
    await store.okInTurn(1);
    await _settle();
    expect(store.calls, hasLength(2)); // b is on its way, and stays there
    final ids = queue.settle('dog', [a, b]);
    await queue.discardDraft('dog');
    // Register still waits for b, and gets it: not sent twice (H5).
    store.ok(1);
    expect(await ids, ['p1', 'p2']);
    await _settle();
    expect(store.deleted, isEmpty);
    // The Register failed and nobody is there: now it is discarded.
    queue.registerEnded('dog');
    await _settle();
    expect(store.deleted, unorderedEquals(['dog/p1', 'dog/p2']));
  });

  test('left while Register runs, and it saves: nothing is deleted (H5)',
      () async {
    final a = _photo(1);
    queue.start('dog', a, uploadedBy: 'me');
    await _settle();
    final ids = queue.settle('dog', [a]);
    await queue.discardDraft('dog');
    store.ok();
    expect(await ids, ['p1']);
    queue
      ..registered('dog')
      ..registerEnded('dog');
    await _settle();
    expect(store.deleted, isEmpty);
  });

  test('left while Register runs, and Register timed out: nothing is deleted',
      () async {
    final a = _photo(1);
    queue.start('dog', a, uploadedBy: 'me');
    await _settle();
    final ids = queue.settle('dog', [a]);
    await queue.discardDraft('dog');
    store.ok();
    expect(await ids, ['p1']);
    // register_dog may still commit on the server: the upkeep decides.
    queue.registerEnded('dog', outcomeUnknown: true);
    await _settle();
    expect(store.deleted, isEmpty);
    await queue.discardDraft('dog');
    await _settle();
    expect(store.deleted, isEmpty);
  });

  test('a registered dog\'s photos are forgotten, never deleted', () async {
    final a = _photo(1);
    queue.start('dog', a, uploadedBy: 'me');
    store.ok();
    await queue.settle('dog', [a]);
    queue.registered('dog');
    await queue.discardDraft('dog');
    await _settle();
    expect(store.deleted, isEmpty);
    expect(queue.statusOf(a), isNull);
  });

  test('without a draft store nothing is sent and Register writes all',
      () async {
    final q = PhotoUploadQueue(null);
    addTearDown(q.dispose);
    final a = _photo(1);
    q.start('dog', a, uploadedBy: 'me');
    expect(q.enabled, isFalse);
    expect(q.statusOf(a), isNull);
    expect(await q.settle('dog', [a]), [null]);
  });
}
