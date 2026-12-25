import 'dart:async';

import 'dart:async';

import 'package:pawid/data/board/board_repository.dart';
import 'package:pawid/data/board/pack_board.dart';

/// The pack board in memory: [rows] answer every board query (sorted and
/// capped like Firestore would), [mine] is the signed-in person's score.
class FakeBoardRepository implements BoardRepository {
  FakeBoardRepository({this.rows = const [], this.mine, this.dogs = const []});

  final List<BoardRow> rows;
  final List<DogScore> dogs;
  final dogQueries = <(BoardPeriod, String, List<String>?)>[];
  final Score? mine;
  final queries = <(BoardPeriod, BoardMetric, String)>[];

  /// No signal: every read of a board fails.
  bool offline = false;

  /// While set, the people board's reads wait for it, then answer with the
  /// rows there were when they were asked.
  Completer<void>? hold;

  @override
  Stream<Score?> watchScore(String uid) => Stream.value(mine);

  @override
  Future<List<BoardRow>> top(
    BoardPeriod period,
    BoardMetric metric, {
    required String week,
  }) async {
    queries.add((period, metric, week));
    final asked = [...rows];
    if (hold case final hold?) await hold.future;
    if (offline) throw Exception('no signal');
    final out = [
      for (final r in asked)
        if (r.score.value(period, metric, week) > 0) r,
    ]..sort((a, b) => b.score
        .value(period, metric, week)
        .compareTo(a.score.value(period, metric, week)));
    return out.take(boardSize).toList();
  }

  @override
  Future<List<DogScore>> topDogs(
    BoardPeriod period, {
    required String week,
    List<String>? ids,
  }) async {
    dogQueries.add((period, week, ids));
    return rankDogs([
      for (final d in dogs)
        if (ids == null || ids.take(maxAreaDogs).contains(d.dogId)) d,
    ], period, week, limit: boardSize);
  }
}
