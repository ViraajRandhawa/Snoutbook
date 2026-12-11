import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../board/board_repository.dart';
import '../board/pack_board.dart';
import 'rows.dart';

/// `scores` and `dog_scores` in place of the Firestore collections. Only the
/// AI service writes them (`board_*` functions); the app reads.
class SupabaseBoardRepository implements BoardRepository {
  SupabaseBoardRepository(this._db);
  final sb.SupabaseClient _db;

  /// The columns the board reads, so the database can grant clients only
  /// these (planned, sb37).
  /// had_hidden_name is read on the person's own row only, for the name sheet.
  static const _scoreColumns =
      'uid, points, met, added, week_key, week_points, week_met, week_added, name';
  static const _dogScoreColumns = 'dog_id, scans, week_key, week_scans, name';

  @override
  Stream<Score?> watchScore(String uid) => watchRead(
        _db,
        'scores',
        () async {
          final row = await _db
              .from('scores')
              .select('$_scoreColumns, had_hidden_name')
              .eq('uid', uid)
              .maybeSingle();
          return row == null ? null : Score.fromMap(camelKeys(row));
        },
        filter: sb.PostgresChangeFilter(
            type: sb.PostgresChangeFilterType.eq, column: 'uid', value: uid),
        deleteKey: 'uid',
        shownKeys: (_) => [uid],
      );

  @override
  Future<List<BoardRow>> top(BoardPeriod period, BoardMetric metric, {required String week}) async {
    final column = switch ((period, metric)) {
      (BoardPeriod.week, BoardMetric.points) => 'week_points',
      (BoardPeriod.week, BoardMetric.met) => 'week_met',
      (BoardPeriod.week, BoardMetric.added) => 'week_added',
      (BoardPeriod.allTime, BoardMetric.points) => 'points',
      (BoardPeriod.allTime, BoardMetric.met) => 'met',
      (BoardPeriod.allTime, BoardMetric.added) => 'added',
    };
    var q = _db.from('scores').select(_scoreColumns).gt(column, 0);
    if (period == BoardPeriod.week) q = q.eq('week_key', week);
    final rows = await q.order(column, ascending: false).limit(boardSize);
    return [
      for (final r in rows) BoardRow(uid: r['uid'] as String, score: Score.fromMap(camelKeys(r))),
    ];
  }

  @override
  Future<List<DogScore>> topDogs(BoardPeriod period, {required String week, List<String>? ids}) async {
    final List<Map<String, dynamic>> rows;
    if (ids == null) {
      final q = _db.from('dog_scores').select(_dogScoreColumns);
      rows = period == BoardPeriod.week
          ? await q.eq('week_key', week).order('week_scans', ascending: false).limit(boardSize)
          : await q.order('scans', ascending: false).limit(boardSize);
    } else {
      if (ids.isEmpty) return const [];
      rows = await _db.from('dog_scores').select(_dogScoreColumns).inFilter('dog_id', ids.take(maxAreaDogs).toList());
    }
    return rankDogs(
        [for (final r in rows) DogScore.fromMap(r['dog_id'] as String, camelKeys(r))], period, week);
  }
}
