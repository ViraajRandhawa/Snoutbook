import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dogs/dog_repository.dart' show firestoreProvider;
import 'pack_board.dart';
import '../../core/env/backend.dart';
import '../supabase/client.dart';
import '../supabase/supabase_board_repository.dart';

/// Reads the pack board (ADR-0031). Read-only: the rules let no client write
/// a score. The board is one query of at most [boardSize] documents, fetched
/// when it is opened or its tab changes, never listened to; the person's own
/// score is the one document listened to.
abstract class BoardRepository {
  Stream<Score?> watchScore(String uid);

  Future<List<BoardRow>> top(
    BoardPeriod period,
    BoardMetric metric, {
    required String week,
  });

  /// The most scanned dogs (round 7). [ids] null: everywhere. Otherwise only
  /// those dogs (an area's, from its pins), at most [maxAreaDogs] of them,
  /// read by id and put in order here.
  Future<List<DogScore>> topDogs(
    BoardPeriod period, {
    required String week,
    List<String>? ids,
  });
}

const boardSize = 50;

/// An area board reads at most this many dogs' counters, nearest first
/// (10 queries of 30).
const maxAreaDogs = 300;

class FirestoreBoardRepository implements BoardRepository {
  FirestoreBoardRepository(this._db);

  final FirebaseFirestore _db;

  @override
  Stream<Score?> watchScore(String uid) => _db
      .collection('scores')
      .doc(uid)
      .snapshots()
      .map((s) => s.exists ? Score.fromMap(s.data()!) : null);

  @override
  Future<List<BoardRow>> top(
    BoardPeriod period,
    BoardMetric metric, {
    required String week,
  }) async {
    final field = switch ((period, metric)) {
      (BoardPeriod.week, BoardMetric.points) => 'weekPoints',
      (BoardPeriod.week, BoardMetric.met) => 'weekMet',
      (BoardPeriod.week, BoardMetric.added) => 'weekAdded',
      (BoardPeriod.allTime, BoardMetric.points) => 'points',
      (BoardPeriod.allTime, BoardMetric.met) => 'met',
      (BoardPeriod.allTime, BoardMetric.added) => 'added',
    };
    Query<Map<String, dynamic>> q = _db.collection('scores');
    // Composite indexes (weekKey, week*) are in firestore.indexes.json.
    if (period == BoardPeriod.week) q = q.where('weekKey', isEqualTo: week);
    final snap = await q
        .where(field, isGreaterThan: 0)
        .orderBy(field, descending: true)
        .limit(boardSize)
        .get();
    return [
      for (final d in snap.docs)
        BoardRow(uid: d.id, score: Score.fromMap(d.data())),
    ];
  }

  @override
  Future<List<DogScore>> topDogs(
    BoardPeriod period, {
    required String week,
    List<String>? ids,
  }) async {
    final scores = _db.collection('dogScores');
    if (ids == null) {
      Query<Map<String, dynamic>> q = scores;
      // Composite index (weekKey, weekScans) is in firestore.indexes.json.
      if (period == BoardPeriod.week) {
        q = q.where('weekKey', isEqualTo: week).orderBy('weekScans', descending: true);
      } else {
        q = q.orderBy('scans', descending: true);
      }
      final snap = await q.limit(boardSize).get();
      return rankDogs(
          [for (final d in snap.docs) DogScore.fromMap(d.id, d.data())],
          period,
          week);
    }
    final wanted = ids.take(maxAreaDogs).toList();
    final snaps = await Future.wait([
      for (var i = 0; i < wanted.length; i += 30)
        scores
            .where(FieldPath.documentId,
                whereIn: wanted.sublist(i, (i + 30).clamp(0, wanted.length)))
            .get(),
    ]);
    return rankDogs([
      for (final snap in snaps)
        for (final d in snap.docs) DogScore.fromMap(d.id, d.data()),
    ], period, week);
  }
}

final boardRepositoryProvider = Provider<BoardRepository>(
  (ref) => kSupabase
      ? SupabaseBoardRepository(ref.watch(supabaseClientProvider))
      : FirestoreBoardRepository(ref.watch(firestoreProvider)),
);

/// The signed-in person's own score, live. Null until they have one.
final myScoreProvider = StreamProvider.autoDispose.family<Score?, String>(
  (ref, uid) => ref.watch(boardRepositoryProvider).watchScore(uid),
);
