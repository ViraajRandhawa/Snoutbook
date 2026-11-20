import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/board/board_repository.dart';
import '../../../data/board/pack_board.dart';

/// The pack board on the You tab (ADR-0031, design A, Vortex's pick
/// 2026-11-21): your own field record with its level, then the board, "this
/// week" first.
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
  late Future<List<BoardRow>> _rows;
  bool? _showName; // what the person just chose, until their score says so
  bool _savingName = false;

  String get _week => weekKeyOf((widget.now ?? DateTime.now)());

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _rows = ref.read(boardRepositoryProvider).top(_period, _metric, week: _week);
  }

  void _choose({BoardPeriod? period, BoardMetric? metric}) {
    setState(() {
      _period = period ?? _period;
      _metric = metric ?? _metric;
      _load();
    });
  }

  Future<void> _setShowName(bool show) async {
    setState(() {
      _showName = show;
      _savingName = true;
    });
    try {
      await ref.read(aiClientProvider).setShowName(show);
      if (mounted) _choose(); // the board now carries (or drops) the name
    } on Exception {
      if (!mounted) return;
      setState(() => _showName = !show);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('We couldn’t change that. Try again.')),
      );
    } finally {
      if (mounted) setState(() => _savingName = false);
    }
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
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show my name on the pack board'),
          subtitle: Text(
            (_showName ?? score.showName)
                ? 'On: others see your name'
                : 'Off: you’re listed as “$hiddenName”',
          ),
          value: _showName ?? score.showName,
          onChanged: _savingName ? null : _setShowName,
        ),
        const SizedBox(height: AppSpace.m),
        Text('THE PACK BOARD', style: text.labelSmall?.copyWith(color: t.inkMuted)),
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
                        : (rows[i].score.name ?? hiddenName),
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
        const SizedBox(height: AppSpace.s),
        Text(
          _period == BoardPeriod.week
              ? 'Resets Monday. Only dogs that are still on Snoutbook count.'
              : 'Only dogs that are still on Snoutbook count.',
          style: text.bodySmall?.copyWith(color: t.inkMuted),
        ),
      ],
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
