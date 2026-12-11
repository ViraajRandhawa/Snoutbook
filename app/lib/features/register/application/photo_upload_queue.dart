import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/ai_client/ai_client.dart' show PhotoNotAllowedException;
import '../../../data/dogs/draft_photos.dart';

/// Where one of the wizard's photos is on its way to the server (ADR-0045).
enum PhotoUploadStatus {
  /// Being written now.
  uploading,

  /// The last try failed; another starts after a pause.
  retrying,

  /// The server has it, as a draft.
  done,

  /// Gave up. Register writes this photo itself, as before early upload.
  failed,
}

class _Upload {
  _Upload(this.dogId, this.photoId, this.bytes, this.uploadedBy);

  final String dogId;
  final String photoId;
  final Uint8List bytes;
  final String uploadedBy;
  PhotoUploadStatus status = PhotoUploadStatus.uploading;
  int attempts = 0;
  Timer? retry;

  /// Register is waiting: the next failure is the last.
  bool hurry = false;

  /// Removed from the wizard: whatever is still running is thrown away.
  bool gone = false;
  final settled = Completer<void>();

  void settle() {
    if (!settled.isCompleted) settled.complete();
  }
}

/// Sends each photo of a registration as soon as it is picked (Vortex,
/// 2026-12-05: "it shouldn't wait till I hit register"), so Register only
/// waits for what is still on its way.
///
/// One queue for the app; photos are grouped by the wizard's dog id and known
/// by the identity of their bytes, as the wizard knows them. Firestore itself
/// keeps an unsent write through bad Wi-Fi and the app going to the
/// background; this queue adds retries with growing pauses for a write the
/// server refused, and the bookkeeping for remove, leave and register.
class PhotoUploadQueue {
  PhotoUploadQueue(
    this._store, {
    this.maxAttempts = 5,
    Duration Function(int failures)? backoff,
    this.turnLimit = const Duration(seconds: 20),
    this.settleLimit = const Duration(minutes: 2),
  }) : _backoff = backoff ?? _defaultBackoff;

  final DraftPhotoStore? _store;
  final int maxAttempts;

  /// How long one upload may hold the line before the next photo goes anyway
  /// (a photo is ~1-2 s on berry; a stuck request must not stop the rest).
  final Duration turnLimit;

  /// The longest [settle] waits with no photo landing before it throws a
  /// [TimeoutException]: a slow photo upload is 45 s on the Pi, then 45 s on
  /// Modal. Each photo that lands starts it again, so a slow network that is
  /// still getting photos through never trips it; only one that has stopped.
  final Duration settleLimit;
  final Duration Function(int failures) _backoff;

  static const _pauses = [2, 4, 8, 16, 32];

  static Duration _defaultBackoff(int failures) =>
      Duration(seconds: _pauses[min(failures, _pauses.length) - 1]);

  final Map<String, Map<Uint8List, _Upload>> _drafts = {};

  /// Every draft photo id written at least once under each dog id, removed
  /// photos included, until its delete is confirmed: what Register must not
  /// leave behind (see [strays]).
  final Map<String, Set<String>> _sent = {};

  /// Dog ids a Register has been tried for: maybe saved, so a leave checks
  /// before it deletes.
  final Set<String> _submitted = {};

  /// Dog ids whose Register is running now: it may still save the dog, so
  /// a leave deletes nothing of theirs (sb35: a leave during a slow Register
  /// deleted photos that Register then sent).
  final Set<String> _registering = {};

  /// Drafts whose wizard was left while their Register ran (H5).
  final Set<String> _leftWhileRegistering = {};

  /// Photos go to berry one at a time (sb33). berry checks one photo at a
  /// time and turns a third request away while one runs and one waits
  /// (LoadGuard's queue of one), so photos picked together would refuse each
  /// other. Requests from elsewhere can still be turned away.
  bool _sending = false;
  final _line = Queue<Completer<void>>();

  /// Null when nothing is being sent (the photo goes at once), else the wait.
  Future<void>? _takeTurn() {
    if (!_sending) {
      _sending = true;
      return null;
    }
    final turn = Completer<void>();
    _line.add(turn);
    return turn.future;
  }

  void _passTurn() {
    if (_line.isEmpty) {
      _sending = false;
    } else {
      _line.removeFirst().complete();
    }
  }
  final _changes = StreamController<void>.broadcast();
  bool _disposed = false;

  /// Fires after any status changes.
  Stream<void> get changes => _changes.stream;

  /// False where there is no draft store (tests); every call is then a no-op.
  bool get enabled => _store != null;

  Map<Uint8List, _Upload> _of(String dogId) =>
      _drafts.putIfAbsent(dogId, LinkedHashMap<Uint8List, _Upload>.identity);

  PhotoUploadStatus? statusOf(Uint8List bytes) {
    for (final draft in _drafts.values) {
      final u = draft[bytes];
      if (u != null) return u.status;
    }
    return null;
  }

  /// The draft photo id [bytes] was sent under, for the tests and the ADR's
  /// "same id on every try".
  String? photoIdOf(String dogId, Uint8List bytes) =>
      _drafts[dogId]?[bytes]?.photoId;

  /// Starts sending [bytes] as one of [dogId]'s photos. Again for the same
  /// bytes does nothing.
  void start(String dogId, Uint8List bytes, {required String uploadedBy}) {
    final store = _store;
    if (store == null || _disposed) return;
    final draft = _of(dogId);
    if (draft.containsKey(bytes)) return;
    final u = _Upload(dogId, store.newDraftPhotoId(dogId), bytes, uploadedBy);
    draft[bytes] = u;
    unawaited(_attempt(u));
  }

  Future<void> _attempt(_Upload u) async {
    if (u.gone || _disposed) return;
    u.retry = null;
    u.status = PhotoUploadStatus.uploading;
    _notify();
    final wait = _takeTurn();
    if (wait != null) await wait;
    // Removed or disposed while waiting: never sent, so nothing to delete.
    if (u.gone || _disposed) {
      _passTurn();
      return;
    }
    if (u.attempts++ == 0) _sent.putIfAbsent(u.dogId, () => {}).add(u.photoId);
    var passed = false;
    void pass() {
      if (passed) return;
      passed = true;
      _passTurn();
    }

    final limit = Timer(turnLimit, pass);
    try {
      try {
        await _store!.uploadDraftPhoto(u.dogId, u.photoId, u.bytes,
            uploadedBy: u.uploadedBy);
      } finally {
        limit.cancel();
        pass();
      }
      if (u.gone) return;
      u.status = PhotoUploadStatus.done;
      u.settle();
    } catch (e) {
      if (u.gone) return;
      // A photo the filter refused (ADR-0052) fails the same way every time.
      if (e is PhotoNotAllowedException ||
          u.hurry ||
          u.attempts >= maxAttempts ||
          _disposed) {
        u.status = PhotoUploadStatus.failed;
        u.settle();
      } else {
        u.status = PhotoUploadStatus.retrying;
        u.retry = Timer(_backoff(u.attempts), () => _attempt(u));
      }
    }
    _notify();
  }

  /// The photo was removed from the wizard (or replaced): stop sending it and
  /// delete what reached the server.
  void remove(String dogId, Uint8List bytes) {
    final u = _drafts[dogId]?.remove(bytes);
    if (u == null) return;
    _drop(u);
    _notify();
  }

  void _drop(_Upload u) {
    u.gone = true;
    u.retry?.cancel();
    u.settle();
    // Firestore sends writes in order, so a delete issued while the photo is
    // still on its way lands after it. A photo never tried has nothing to
    // delete.
    if (u.attempts > 0) {
      unawaited(_store!
          .deleteDraftPhoto(u.dogId, u.photoId)
          .then((_) => _sent[u.dogId]?.remove(u.photoId))
          .catchError((Object _) => false));
    }
  }

  /// The wizard for [dogId] was left without registering: delete its photos.
  /// If a Register was tried, the dog may have been saved after all (the
  /// reply was lost), so it asks first and deletes only when there is no
  /// dog; if it can't tell, it leaves them to the upkeep job.
  Future<void> discardDraft(String dogId) async {
    // Left while its Register runs: the Register still waits for these
    // photos and lists the strays, so nothing changes until it ends; then a
    // failed one is discarded as usual (H5).
    if (_registering.contains(dogId)) {
      _leftWhileRegistering.add(dogId);
      return;
    }
    _sent.remove(dogId); // what is not deleted here, the upkeep job is
    final draft = _drafts.remove(dogId);
    if (draft == null || draft.isEmpty) return;
    for (final u in draft.values) {
      u.retry?.cancel();
      u.gone = true;
      u.settle();
    }
    _notify();
    if (_submitted.remove(dogId)) {
      try {
        if (await _store!.dogExists(dogId)) return;
      } catch (_) {
        return;
      }
    }
    for (final u in draft.values) {
      u.gone = false; // _drop sets it again
      _drop(u);
    }
  }

  /// Waits for [photos] (the draft's, in its order) to be on the server and
  /// returns each one's draft photo id, or null for a photo Register has to
  /// write itself. A photo waiting to retry is tried at once, and once only:
  /// the person is watching. [onUploaded] counts photos as they land.
  Future<List<String?>> settle(String dogId, List<Uint8List> photos,
      {void Function(int uploaded)? onUploaded}) async {
    _submitted.add(dogId);
    _registering.add(dogId);
    final draft = _drafts[dogId];
    if (draft == null) return List<String?>.filled(photos.length, null);
    final waits = <Future<void>>[];
    final stalled = Completer<void>();
    void stuck() {
      if (!stalled.isCompleted) {
        stalled.completeError(TimeoutException('no photo landed', settleLimit));
      }
    }

    Timer? idle;
    var uploaded = 0;
    void count() => onUploaded?.call(++uploaded);
    for (final bytes in photos) {
      final u = draft[bytes];
      if (u == null) continue;
      u.hurry = true;
      if (u.status == PhotoUploadStatus.done) {
        count();
      } else {
        if (u.status == PhotoUploadStatus.retrying) {
          u.retry?.cancel();
          unawaited(_attempt(u));
        }
        waits.add(u.settled.future.then((_) {
          if (u.status == PhotoUploadStatus.done) count();
          idle?.cancel();
          idle = Timer(settleLimit, stuck);
        }));
      }
    }
    // Each attempt ends with its HTTP timeouts; this is the backstop, so Add
    // can never wait forever (H2). Add's error is the retry.
    idle = Timer(settleLimit, stuck);
    try {
      await Future.any([Future.wait(waits), stalled.future]);
    } finally {
      idle?.cancel();
    }
    return [
      for (final bytes in photos)
        draft[bytes]?.status == PhotoUploadStatus.done
            ? draft[bytes]!.photoId
            : null,
    ];
  }

  /// Draft photo ids under [dogId] that are not in [kept] (what [settle]
  /// returned) and whose delete is not confirmed: photos removed or replaced
  /// while their delete was lost or still queued, and failed ones. Register
  /// deletes them in the dog's batch, so no draft is left under a public dog
  /// (General's review of #65). Sorted, for the tests.
  List<String> strays(String dogId, List<String?> kept) {
    final keep = kept.whereType<String>().toSet();
    return [...?_sent[dogId]?.where((id) => !keep.contains(id))]..sort();
  }

  /// The Register for [dogId] has ended, saved or not. [outcomeUnknown]: the
  /// app stopped waiting for register_dog, which may still commit on the
  /// server, so a draft left meanwhile is forgotten, never deleted (its
  /// photos may be the dog's); the upkeep job sweeps them if not.
  void registerEnded(String dogId, {bool outcomeUnknown = false}) {
    _registering.remove(dogId);
    // A saved dog's draft is gone already ([registered]).
    if (_leftWhileRegistering.remove(dogId) && _drafts.containsKey(dogId)) {
      if (outcomeUnknown) {
        registered(dogId);
      } else {
        unawaited(discardDraft(dogId));
      }
    }
  }

  /// [dogId] is registered: its photos are the dog's now, so they are
  /// forgotten, never deleted. A photo that failed never reached the server
  /// (Firestore reports only a refused write) and was written by Register.
  void registered(String dogId) {
    _submitted.remove(dogId);
    _sent.remove(dogId);
    final draft = _drafts.remove(dogId);
    if (draft == null) return;
    for (final u in draft.values) {
      u.retry?.cancel();
      u.gone = true;
      u.settle();
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) _changes.add(null);
  }

  void dispose() {
    _disposed = true;
    for (final draft in _drafts.values) {
      for (final u in draft.values) {
        u.retry?.cancel();
        u.settle();
      }
    }
    // Photos waiting their turn wake, see _disposed and stop.
    while (_line.isNotEmpty) {
      _line.removeFirst().complete();
    }
    _changes.close();
  }
}

final photoUploadQueueProvider = Provider<PhotoUploadQueue>((ref) {
  final queue = PhotoUploadQueue(ref.watch(draftPhotoStoreProvider));
  ref.onDispose(queue.dispose);
  return queue;
});

/// Ticks on every upload status change, for the photo tiles' marks.
final photoUploadChangesProvider = StreamProvider<int>((ref) {
  var n = 0;
  return ref.watch(photoUploadQueueProvider).changes.map((_) => ++n);
});
