import 'package:flutter/material.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/motion/springs.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/board/pack_board.dart';
import '../../shell/presentation/name_edit.dart';
import 'board_widgets.dart';

/// The top of You (spec 3.7): your initial on a disc coloured by your rank,
/// your name (tap to change it, `Done` saves), `PUP · 43 PTS` and a thin bar
/// to the next level, `7 TO SNIFFER`.
class YouHeader extends StatefulWidget {
  const YouHeader({super.key, required this.user, required this.score, this.rank});

  final AppUser? user;
  final Score score;

  /// Your place on the board shown below, if you're on it.
  final int? rank;

  @override
  State<YouHeader> createState() => _YouHeaderState();
}

class _YouHeaderState extends State<YouHeader> {
  bool _editing = false;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final points = widget.score.points;
    final level = levelFor(points);
    final next = nextLevel(points);
    final progress = next == null
        ? 1.0
        : (points - level.from) / (next.from - level.from);
    final name = widget.user?.name;
    final rank = widget.rank;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InitialDisc(
          name: name ?? '',
          size: 56,
          fill: rank == null ? null : placeColor(t, rank),
        ),
        const SizedBox(width: AppSpace.m),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_editing && widget.user != null)
                NameEditField(
                  user: widget.user!,
                  style: Theme.of(context).textTheme.titleLarge,
                  onClose: () => setState(() => _editing = false),
                )
              else
                Semantics(
                  button: true,
                  label: 'Your name, ${name ?? 'not set'}. Change',
                  excludeSemantics: true,
                  child: InkWell(
                    key: const Key('you-name'),
                    onTap: widget.user == null
                        ? null
                        : () => setState(() => _editing = true),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            name ?? 'Add your name',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.headlineSmall,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(PhosphorIcons.pencilSimple(),
                            size: 16, color: t.inkMuted),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                '${level.name.toUpperCase()} · $points PTS',
                key: const Key('you-level'),
                style: text.labelMedium?.copyWith(color: t.inkMuted),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(child: _LevelBar(progress: progress.clamp(0.0, 1.0))),
                  const SizedBox(width: 8),
                  Text(
                    next == null
                        ? 'TOP LEVEL'
                        : '${next.from - points} TO ${next.name.toUpperCase()}',
                    style: text.labelSmall?.copyWith(color: t.inkMuted),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The thin bar to the next level; it fills on the smooth spring.
class _LevelBar extends StatelessWidget {
  const _LevelBar({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: progress),
      duration: AppMotion.durationOf(context, AppSprings.smooth),
      curve: AppMotion.curveOf(context, AppSprings.smooth),
      builder: (context, v, _) => Container(
        height: 6,
        decoration: BoxDecoration(
          color: t.rule,
          borderRadius: BorderRadius.circular(3),
        ),
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: v.clamp(0.0, 1.0),
          child: Container(
            decoration: BoxDecoration(
              color: t.highlighter,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
      ),
    );
  }
}
