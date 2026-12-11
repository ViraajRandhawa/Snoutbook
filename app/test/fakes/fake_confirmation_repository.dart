import 'dart:async';

import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/scan/scan_result.dart';

/// Scan confirmations in memory. [answers] records what was written; [fail]
/// makes every write throw, as the rules do for an expired receipt.
class FakeConfirmationRepository implements ConfirmationRepository {
  FakeConfirmationRepository({
    this.admin = false,
    List<ScanConfirmation> toReview = const [],
    List<ScanConfirmation> learned = const [],
    this.fail = false,
    this.deletesUnseen = false,
  })  : _toReview = [...toReview],
        _learned = [...learned];

  final bool admin;
  bool fail;

  /// As on Supabase: a delete is not reported to a filtered watch.
  final bool deletesUnseen;
  final List<ScanConfirmation> _toReview;
  final List<ScanConfirmation> _learned;
  final answers = <({String dogId, bool yes, String scanId, int rank})>[];
  final reviews = <(String, bool)>[];
  final removed = <String>[];
  final _changes = StreamController<void>.broadcast();

  @override
  Future<void> answer({
    required String uid,
    required Dog dog,
    required bool yes,
    required ConfirmationTicket ticket,
    required int rank,
    required double score,
    double? breedAgreement,
  }) async {
    if (fail) throw StateError('permission-denied');
    answers.add((dogId: dog.id, yes: yes, scanId: ticket.scanId, rank: rank));
  }

  final picks = <({String? dogId, String scanId})>[];
  /// The opt-in each of [picks] was made with.
  final trainingOks = <bool>[];
  final linked = <(String, String)>[];

  /// What [myPicks] returns, newest first; a pick is put in front.
  final history = <PickRecord>[];
  Object? pickError;

  /// When set, a pick waits for it first (a save that hangs).
  Future<void>? pickHold;

  @override
  Future<void> pick({
    required String uid,
    required Dog? dog,
    required PickRound round,
    required ConfirmationTicket ticket,
    bool trainingOk = false,
  }) async {
    if (pickHold case final hold?) await hold;
    if (pickError case final e?) throw e;
    picks.add((dogId: dog?.id, scanId: ticket.scanId));
    trainingOks.add(trainingOk);
    history.insert(
        0, PickRecord(dogId: dog?.id, topDogId: round.offer.topDogId));
  }

  @override
  Future<void> linkNewDog({
    required String scanId,
    required String dogId,
  }) async =>
      linked.add((scanId, dogId));

  @override
  Future<List<PickRecord>> myPicks(String uid) async => [...history];

  Stream<List<ScanConfirmation>> _live(List<ScanConfirmation> Function() f) {
    late final StreamController<List<ScanConfirmation>> c;
    StreamSubscription<void>? sub;
    c = StreamController<List<ScanConfirmation>>(
      onListen: () {
        c.add(f());
        sub = _changes.stream.listen((_) => c.add(f()));
      },
      onCancel: () => sub?.cancel(),
    );
    return c.stream;
  }

  @override
  Stream<List<ScanConfirmation>> watchToReview() =>
      _live(() => [..._toReview]);

  @override
  Stream<List<ScanConfirmation>> watchLearned({
    required String dogId,
    required String uid,
  }) =>
      _live(() => [
            for (final c in _learned)
              if (c.dogId == dogId) c,
          ]);

  @override
  Future<void> review({
    required ScanConfirmation item,
    required String uid,
    required bool approve,
  }) async {
    if (fail) throw StateError('permission-denied');
    reviews.add((item.id, approve));
    _toReview.removeWhere((c) => c.id == item.id);
    _changes.add(null);
  }

  @override
  Future<void> remove(String id) async {
    if (fail) throw StateError('permission-denied');
    removed.add(id);
    _learned.removeWhere((c) => c.id == id);
    if (!deletesUnseen) _changes.add(null);
  }


  @override
  Future<bool> isAdmin() async => admin;
}
