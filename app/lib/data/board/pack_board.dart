/// The pack board (ADR-0031): scores, levels and weeks as the app reads them.
///
/// Only the AI service writes scores (`ai-service/app/admin/scoreboard.py`);
/// the app reads `scores/{uid}` and never computes points itself. What it does
/// compute must agree with the service: [weekKeyOf] is the same ISO week in
/// India time, so "this week" means the same Monday to Sunday on both sides.
library;

import '../auth/app_user.dart' show realName;

enum BoardPeriod { week, allTime }

enum BoardMetric { points, met, added }

/// One person's numbers. All-time ones next to this week's; a score last
/// written in an earlier week still carries that week's numbers, which
/// [value] reads as zero.
class Score {
  const Score({
    this.points = 0,
    this.met = 0,
    this.added = 0,
    this.weekKey,
    this.weekPoints = 0,
    this.weekMet = 0,
    this.weekAdded = 0,
    this.name,
    this.hadHiddenName = false,
  });

  factory Score.fromMap(Map<String, dynamic> d) {
    int n(String k) => (d[k] as num?)?.toInt() ?? 0;
    final name = d['name'];
    return Score(
      points: n('points'),
      met: n('met'),
      added: n('added'),
      weekKey: d['weekKey'] as String?,
      weekPoints: n('weekPoints'),
      weekMet: n('weekMet'),
      weekAdded: n('weekAdded'),
      name: name is String ? realName(name) : null,
      hadHiddenName: d['hadHiddenName'] == true,
    );
  }

  final int points;
  final int met;
  final int added;
  final String? weekKey;
  final int weekPoints;
  final int weekMet;
  final int weekAdded;
  /// The person's own name, or null when they have none yet (round 8, R12:
  /// never "Someone", never a generated name). A score without one counts
  /// but gets no row until they name themselves.
  final String? name;

  /// Set by the round 7 migration on the scores of people who had hidden
  /// their name: the app tells them, once, that it now shows.
  final bool hadHiddenName;

  int value(BoardPeriod period, BoardMetric metric, String currentWeek) {
    if (period == BoardPeriod.week && weekKey != currentWeek) return 0;
    return switch ((period, metric)) {
      (BoardPeriod.week, BoardMetric.points) => weekPoints,
      (BoardPeriod.week, BoardMetric.met) => weekMet,
      (BoardPeriod.week, BoardMetric.added) => weekAdded,
      (BoardPeriod.allTime, BoardMetric.points) => points,
      (BoardPeriod.allTime, BoardMetric.met) => met,
      (BoardPeriod.allTime, BoardMetric.added) => added,
    };
  }
}

/// One dog on the dog board (round 7, `dogScores/{dogId}`): how many people
/// scanned it, counted once per person per dog per day. Written only by the
/// service; it carries no place.
class DogScore {
  const DogScore({
    required this.dogId,
    this.name,
    this.scans = 0,
    this.weekKey,
    this.weekScans = 0,
  });

  factory DogScore.fromMap(String dogId, Map<String, dynamic> d) {
    int n(String k) => (d[k] as num?)?.toInt() ?? 0;
    final name = d['name'];
    return DogScore(
      dogId: dogId,
      name: name is String && name.trim().isNotEmpty ? name.trim() : null,
      scans: n('scans'),
      weekKey: d['weekKey'] as String?,
      weekScans: n('weekScans'),
    );
  }

  final String dogId;
  final String? name;
  final int scans;
  final String? weekKey;
  final int weekScans;

  int value(BoardPeriod period, String currentWeek) => switch (period) {
        BoardPeriod.allTime => scans,
        BoardPeriod.week => weekKey == currentWeek ? weekScans : 0,
      };
}

/// The dogs of [scores] that score in [period], most scanned first, at most
/// [limit]: how an area's dogs, read by id, are put in order on the phone.
List<DogScore> rankDogs(
  Iterable<DogScore> scores,
  BoardPeriod period,
  String week, {
  int limit = 50,
}) =>
    ([
      for (final s in scores)
        if (s.value(period, week) > 0) s,
    ]..sort((a, b) {
            final by = b.value(period, week).compareTo(a.value(period, week));
            return by != 0 ? by : a.dogId.compareTo(b.dogId);
          }))
        .take(limit)
        .toList();

class BoardRow {
  const BoardRow({required this.uid, required this.score});

  final String uid;
  final Score score;
}

/// The rows that may show: only people with a real name (R12). Their ranks
/// are counted among these rows, so the board never skips a number.
List<BoardRow> namedRows(Iterable<BoardRow> rows) =>
    [for (final r in rows) if (realName(r.score.name) != null) r];

class Level {
  const Level(this.number, this.name, this.from);

  final int number;
  final String name;
  final int from; // points
}

const levels = [
  Level(1, 'Pup', 0),
  Level(2, 'Sniffer', 50),
  Level(3, 'Tracker', 150),
  Level(4, 'Ranger', 400),
  Level(5, 'Pack leader', 1000),
];

Level levelFor(int points) => levels.lastWhere((l) => points >= l.from);

/// The level after [points]' one, or null at the top.
Level? nextLevel(int points) {
  for (final l in levels) {
    if (l.from > points) return l;
  }
  return null;
}

/// ISO week in India time, e.g. `2026-W47`, exactly as `scoreboard.week_key`.
String weekKeyOf(DateTime now) {
  final ist = now.toUtc().add(const Duration(hours: 5, minutes: 30));
  final day = DateTime.utc(ist.year, ist.month, ist.day);
  // The ISO year is the one this week's Thursday falls in.
  final thursday = day.add(Duration(days: DateTime.thursday - day.weekday));
  final week = thursday.difference(DateTime.utc(thursday.year)).inDays ~/ 7 + 1;
  return '${thursday.year}-W${week.toString().padLeft(2, '0')}';
}

/// How long this board week has left: it ends at Monday 00:00 India time,
/// when [weekKeyOf] moves on.
Duration weekLeft(DateTime now) {
  final ist = now.toUtc().add(const Duration(hours: 5, minutes: 30));
  final day = DateTime.utc(ist.year, ist.month, ist.day);
  final monday = day.add(Duration(days: 8 - day.weekday));
  return monday.difference(DateTime.utc(
      ist.year, ist.month, ist.day, ist.hour, ist.minute, ist.second));
}

/// `RESETS IN 2D 4H` (spec 3.7): days and hours, hours alone in the last
/// day, minutes in the last hour.
String resetsInLabel(DateTime now) {
  final left = weekLeft(now);
  final d = left.inDays;
  final h = left.inHours % 24;
  if (d > 0) return 'RESETS IN ${d}D ${h}H';
  if (h > 0) return 'RESETS IN ${h}H';
  final m = left.inMinutes < 1 ? 1 : left.inMinutes;
  return 'RESETS IN ${m}M';
}

/// Points [mine] needs to pass [theirs]: one more than the gap.
int pointsToPass(int mine, int theirs) => theirs - mine + 1;

/// The pinned line under the board: `YOU · #6 · 12 PTS TO PASS ASHA` (spec
/// 3.7). [rank] is null when you aren't among the rows read; [above] is the
/// row to pass, null at the top.
String youLine({int? rank, required int mine, BoardRow? above, required int Function(Score) value}) {
  final parts = <String>['YOU', if (rank != null) '#$rank'];
  if (above == null) {
    parts.add(rank == 1 ? 'TOP DOG' : '$mine PTS');
  } else {
    parts.add('${pointsToPass(mine, value(above.score))} PTS TO PASS '
        '${(above.score.name ?? '').toUpperCase()}');
  }
  return parts.join(' · ');
}
