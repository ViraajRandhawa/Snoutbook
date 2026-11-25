import 'dart:async';

import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/scan/scan_result.dart';

/// Scan confirmations in memory. [answers] records what was written; [fail]
/// makes every write throw, as the rules do for an expired receipt.
class FakeConfirmationRepository implements ConfirmationRepository {
  FakeConfirmationRepository({
    this.admin = false,
    this.setting = ReviewerSetting.admin,
    List<ScanConfirmation> toReview = const [],
    List<ScanConfirmation> learned = const [],
    this.fail = false,
  })  : _toReview = [...toReview],
        _learned = [...learned];

  final bool admin;
  final ReviewerSetting setting;
  bool fail;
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
  Stream<List<ScanConfirmation>> watchToReview({
    required String uid,
    required bool admin,
  }) =>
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
    required String id,
    required String uid,
    required bool approve,
  }) async {
    if (fail) throw StateError('permission-denied');
    reviews.add((id, approve));
    _toReview.removeWhere((c) => c.id == id);
    _changes.add(null);
  }

  @override
  Future<void> remove(String id) async {
    if (fail) throw StateError('permission-denied');
    removed.add(id);
    _learned.removeWhere((c) => c.id == id);
    _changes.add(null);
  }

  @override
  Stream<ReviewerSetting> watchReviewerSetting() => Stream.value(setting);

  @override
  Future<bool> isAdmin() async => admin;
}
