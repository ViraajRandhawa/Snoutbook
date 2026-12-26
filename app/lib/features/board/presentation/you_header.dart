import 'package:flutter/material.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../core/widgets/notebook/tape.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/board/pack_board.dart';
import '../../shell/presentation/name_edit.dart';
import '../../username/presentation/my_username_line.dart';
import 'board_widgets.dart';
import '../../avatar/presentation/user_avatar.dart';

/// The top of You (R9-2, notes/r9-mockups/you.html): a taped card with your
/// initial in a pencil ring, your whole name (tap to change it, `Done`
/// saves), `PUP · 43 PTS`, then MET / ADDED / your place on the board.
class YouHeader extends StatefulWidget {
  const YouHeader({
    super.key,
    required this.user,
    required this.score,
    this.rank,
    this.rankLabel = 'THIS WEEK',
  });

  final AppUser? user;
  final Score score;

  /// Your place on the board shown below, if you're on it.
  final int? rank;

  /// The board's period, under [rank]: `THIS WEEK` or `ALL TIME`.
  final String rankLabel;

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
    final user = widget.user;
    final name = user?.name;
    final rank = widget.rank;
    final change = user == null ? null : () => setState(() => _editing = true);
    final nameStyle = text.headlineSmall?.copyWith(fontSize: 30, height: 32 / 30);

    final card = Container(
      key: const Key('you-card'),
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      decoration: BoxDecoration(
        color: t.raised,
        border: Border.all(color: t.rule),
        borderRadius: BorderRadius.circular(6),
        boxShadow: [BoxShadow(color: t.rule, offset: const Offset(0, 1))],
      ),
      child: ReadApart(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Avatar(name: name ?? '', seed: '${user?.uid ?? name}me', uid: user?.uid),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_editing && user != null)
                      NameEditField(
                        user: user,
                        style: text.titleLarge,
                        onClose: () => setState(() => _editing = false),
                      )
                    else
                      Semantics(
                        button: true,
                        label: 'Your name, ${name ?? 'not set'}. Change',
                        onTap: change,
                        excludeSemantics: true,
                        child: InkWell(
                          key: const Key('you-name'),
                          onTap: change,
                          // The whole name, wrapping; the pencil follows
                          // its last word.
                          child: Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text.rich(
                              TextSpan(children: [
                                TextSpan(text: name ?? 'Add your name'),
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsets.only(left: 6),
                                    child: Icon(PhosphorIcons.pencilSimple(),
                                        size: 18, color: t.inkMuted),
                                  ),
                                ),
                              ]),
                              style: nameStyle,
                            ),
                          ),
                        ),
                      ),
                    if (user != null)
                      MyUsernameLine(uid: user.uid, displayName: name),
                    const SizedBox(height: 6),
                    Text(
                      '${level.name.toUpperCase()} · $points PTS',
                      key: const Key('you-level'),
                      style: text.labelMedium?.copyWith(color: t.inkMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 2,
            child: CustomPaint(
              painter: _RulePainter(color: t.rule, seed: 'you-stats'),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Stat(key: const Key('you-met'), value: '${widget.score.met}', label: 'MET'),
              _Stat(key: const Key('you-added'), value: '${widget.score.added}', label: 'ADDED'),
              _Stat(
                key: const Key('you-rank'),
                value: rank == null ? '—' : '#$rank',
                label: widget.rankLabel,
              ),
            ],
          ),
        ],
      )),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        card,
        const Positioned(
          top: -10,
          left: 22,
          child: Tape(width: 74, height: 20),
        ),
      ],
    );
  }
}

/// Your initial on a highlighter disc inside a pencil ring.
class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, required this.seed, this.uid});

  final String name;
  final String seed;
  final String? uid;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return SizedBox.square(
      dimension: 72,
      child: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: UserAvatar(
                  uid: uid,
                  size: 60,
                  showBusy: true,
                  fallback: InitialDisc(name: name, size: 60, fill: t.highlighter)),
            ),
          ),
          Positioned.fill(
            child: CustomPaint(
              painter: PencilPainter(seed: seed, color: t.ink, width: 1.8),
            ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({super.key, required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: MergeSemantics(child: Column(
        children: [
          Text(value,
              textAlign: TextAlign.center,
              style: text.headlineSmall?.copyWith(color: t.ink)),
          Text(label,
              textAlign: TextAlign.center,
              style: text.labelMedium?.copyWith(color: t.inkMuted)),
        ],
      )),
    );
  }
}

/// A light pencil rule across the card, above the numbers.
class _RulePainter extends CustomPainter {
  const _RulePainter({required this.color, required this.seed});

  final Color color;
  final Object seed;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    canvas.drawPath(
      Pencil.line(Offset(0, y), Offset(size.width, y), seed: seed, jitter: 0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.2
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RulePainter old) => old.color != color || old.seed != seed;
}
