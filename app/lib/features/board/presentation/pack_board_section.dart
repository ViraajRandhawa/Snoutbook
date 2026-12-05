import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/board/board_repository.dart';
import '../../../data/board/pack_board.dart';
import '../application/area_dogs.dart';

/// Which board: people's points, or the most scanned dogs (round 7).
enum BoardTab { people, dogs }

/// Where the dog board counts from.
enum DogScope { area, everywhere }

/// The pack board on the You tab (ADR-0031, design A, Vortex's pick
/// 2026-11-21): your own field record with its level, then the board, "this
/// week" first. Round 7 adds a Dogs tab: the most scanned dogs, near you or
/// everywhere; a dog shows by its name only, never a place.
///
/// Reads: the person's own score (one document, live) and one board of at
/// most [boardSize] scores each time it opens or its tab changes.
class PackBoardSection extends ConsumerStatefulWidget {
  const PackBoardSection({super.key, required this.uid, this.now});

  final String uid;

  /// For tests: the moment that decides which week "this week" is.
  final DateTime Function()? now;

  @override
  ConsumerState<PackBoardSection> createState() => _PackBoardSectionState();
}

class _PackBoardSectionState extends ConsumerState<PackBoardSection> {
  BoardPeriod _period = BoardPeriod.week;
  BoardMetric _metric = BoardMetric.points;
  BoardTab _tab = BoardTab.people;
  DogScope _scope = DogScope.area;
  late Future<List<BoardRow>> _rows;
  Future<List<DogScore>>? _dogs;

  /// Near you was asked for but the phone's area isn't known.
  bool _noArea = false;

  String get _week => weekKeyOf((widget.now ?? DateTime.now)());

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final board = ref.read(boardRepositoryProvider);
    if (_tab == BoardTab.people) {
      _rows = board.top(_period, _metric, week: _week);
      return;
    }
    final period = _period;
    final week = _week;
    if (_scope == DogScope.everywhere) {
      _noArea = false;
      _dogs = board.topDogs(period, week: week);
      return;
    }
    _dogs = ref.read(areaDogIdsProvider.future).then((ids) {
      if (mounted) setState(() => _noArea = ids == null);
      if (ids == null || ids.isEmpty) return const <DogScore>[];
      return board.topDogs(period, week: week, ids: ids);
    });
  }

  void _choose({
    BoardPeriod? period,
    BoardMetric? metric,
    BoardTab? tab,
    DogScope? scope,
  }) {
    setState(() {
      _period = period ?? _period;
      _metric = metric ?? _metric;
      _tab = tab ?? _tab;
      _scope = scope ?? _scope;
      _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final score = ref.watch(myScoreProvider(widget.uid)).value ?? const Score();
    final week = _week;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _OwnCard(score: score),
        const SizedBox(height: AppSpace.xs),
        Text(
          'Everyone on the board shows by the name in Settings.',
          style: text.bodySmall?.copyWith(color: t.inkMuted),
        ),
        const SizedBox(height: AppSpace.m),
        Text('THE PACK BOARD', style: text.labelSmall?.copyWith(color: t.inkMuted)),
        const SizedBox(height: AppSpace.s),
        SegmentedButton<BoardTab>(
          key: const Key('board-tabs'),
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: BoardTab.people, label: Text('People')),
            ButtonSegment(value: BoardTab.dogs, label: Text('Dogs')),
          ],
          selected: {_tab},
          onSelectionChanged: (s) => _choose(tab: s.first),
        ),
        const SizedBox(height: AppSpace.s),
        Wrap(
          spacing: AppSpace.s,
          runSpacing: AppSpace.xs,
          children: [
            for (final (p, label) in const [
              (BoardPeriod.week, 'THIS WEEK'),
              (BoardPeriod.allTime, 'ALL TIME'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _period == p,
                onSelected: (_) => _choose(period: p),
              ),
          ],
        ),
        if (_tab == BoardTab.people) ...[
          const SizedBox(height: AppSpace.xs),
          Wrap(
            spacing: AppSpace.s,
            runSpacing: AppSpace.xs,
            children: [
              for (final (m, label) in const [
                (BoardMetric.points, 'POINTS'),
                (BoardMetric.met, 'DOGS MET'),
                (BoardMetric.added, 'DOGS ADDED'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _metric == m,
                  onSelected: (_) => _choose(metric: m),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.s),
          FutureBuilder<List<BoardRow>>(
            future: _rows,
            builder: (context, snap) {
              if (snap.hasError) {
                return Text(
                  'We couldn’t load the board. Check your connection.',
                  style: text.bodyMedium?.copyWith(color: t.inkMuted),
                );
              }
              if (!snap.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(AppSpace.m),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final rows = [
                for (final r in snap.data!)
                  if (r.score.value(_period, _metric, week) > 0) r,
              ];
              if (rows.isEmpty) {
                return Text(
                  _period == BoardPeriod.week
                      ? 'Nobody’s on the board yet this week. Scan a dog someone '
                          'else added to get on it.'
                      : 'Nobody’s on the board yet. Scan a dog someone else '
                          'added to get on it.',
                  style: text.bodyMedium?.copyWith(color: t.inkMuted),
                );
              }
              return Column(
                children: [
                  for (var i = 0; i < rows.length; i++)
                    _BoardLine(
                      rank: i + 1,
                      name: rows[i].uid == widget.uid
                          ? 'You'
                          : (rows[i].score.name ?? unnamedPlayer),
                      you: rows[i].uid == widget.uid,
                      value: rows[i].score.value(_period, _metric, week),
                      unit: switch (_metric) {
                        BoardMetric.points => 'PTS',
                        BoardMetric.met => 'MET',
                        BoardMetric.added => 'ADDED',
                      },
                    ),
                ],
              );
            },
          ),
        ] else ...[
          const SizedBox(height: AppSpace.xs),
          Wrap(
            spacing: AppSpace.s,
            runSpacing: AppSpace.xs,
            children: [
              for (final (sc, label) in const [
                (DogScope.area, 'NEAR YOU'),
                (DogScope.everywhere, 'EVERYWHERE'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _scope == sc,
                  onSelected: (_) => _choose(scope: sc),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.s),
          _dogBoard(context, week),
        ],
        const SizedBox(height: AppSpace.s),
        Text(
          switch ((_tab, _period)) {
            (BoardTab.dogs, BoardPeriod.week) =>
              'Resets Monday. Each person counts once a day per dog.',
            (BoardTab.dogs, _) => 'Each person counts once a day per dog.',
            (_, BoardPeriod.week) =>
              'Resets Monday. Only dogs that are still on Snoutbook count.',
            _ => 'Only dogs that are still on Snoutbook count.',
          },
          style: text.bodySmall?.copyWith(color: t.inkMuted),
        ),
      ],
    );
  }

  Widget _dogBoard(BuildContext context, String week) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium?.copyWith(color: t.inkMuted);
    return FutureBuilder<List<DogScore>>(
      future: _dogs,
      builder: (context, snap) {
        if (snap.hasError) {
          return Text('We couldn’t load the board. Check your connection.',
              style: muted);
        }
        if (!snap.hasData) {
          return const Padding(
            padding: EdgeInsets.all(AppSpace.m),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final dogs = snap.data!;
        if (dogs.isEmpty) {
          return Text(
            _scope == DogScope.area && _noArea
                ? 'Turn on location to see the dogs near you, or choose '
                    'Everywhere.'
                : _period == BoardPeriod.week
                    ? 'No dog has been scanned here yet this week.'
                    : 'No dog has been scanned here yet.',
            style: muted,
          );
        }
        return Column(
          children: [
            for (var i = 0; i < dogs.length; i++)
              InkWell(
                onTap: () => context.push('/dog/${dogs[i].dogId}'),
                child: _BoardLine(
                  rank: i + 1,
                  name: dogs[i].name ?? 'A dog',
                  you: false,
                  value: dogs[i].value(_period, week),
                  unit: dogs[i].value(_period, week) == 1 ? 'SCAN' : 'SCANS',
                ),
              ),
          ],
        );
      },
    );
  }
}

/// "LEVEL 3 · TRACKER · 312 points · 23 dogs met · 6 added · 88 to Ranger".
class _OwnCard extends StatelessWidget {
  const _OwnCard({required this.score});

  final Score score;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final level = levelFor(score.points);
    final next = nextLevel(score.points);
    final facts = [
      '${score.met} ${score.met == 1 ? 'dog' : 'dogs'} met',
      '${score.added} added',
      if (next != null) '${next.from - score.points} to ${next.name}' else 'top level',
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.all(AppSpace.m),
      decoration: BoxDecoration(
        color: t.raised,
        border: Border.all(color: t.rule),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'LEVEL ${level.number}',
            style: text.labelSmall?.copyWith(color: t.inkMuted),
          ),
          Text(level.name.toUpperCase(), style: text.headlineMedium),
          const SizedBox(height: AppSpace.xs),
          Text(
            '${score.points} ${score.points == 1 ? 'point' : 'points'}',
            style: text.titleMedium,
          ),
          Text(facts, style: text.bodySmall?.copyWith(color: t.inkMuted)),
        ],
      ),
    );
  }
}

class _BoardLine extends StatelessWidget {
  const _BoardLine({
    required this.rank,
    required this.name,
    required this.you,
    required this.value,
    required this.unit,
  });

  final int rank;
  final String name;
  final bool you;
  final int value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return Container(
      decoration: BoxDecoration(
        color: you ? t.highlighter : null,
        border: Border(bottom: BorderSide(color: t.rule)),
      ),
      padding: const EdgeInsets.symmetric(
        vertical: AppSpace.s,
        horizontal: AppSpace.xs,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 32,
            child: Text(
              '$rank',
              style: text.titleMedium?.copyWith(
                color: you ? t.onHighlighter : t.inkMuted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              name,
              style: text.bodyLarge?.copyWith(color: you ? t.onHighlighter : null),
            ),
          ),
          if (rank == 1)
            Padding(
              padding: const EdgeInsets.only(right: AppSpace.s),
              child: Text(
                'TOP DOG',
                style: text.labelSmall?.copyWith(
                  color: you ? t.onHighlighter : t.greenInk,
                ),
              ),
            ),
          Text(
            '$value $unit',
            style: text.labelLarge?.copyWith(color: you ? t.onHighlighter : null),
          ),
        ],
      ),
    );
  }
}
