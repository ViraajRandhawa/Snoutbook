import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/location/geohash.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/motion/springs.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/decode_width.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../core/widgets/entrance.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/inset_group.dart' show PencilSeparator;
import '../../../core/widgets/notebook/highlighter.dart';
import '../../../core/widgets/notebook/notebook_objects.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../core/widgets/not_loaded.dart';
import '../../../core/widgets/points_pop.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/breeds/breed_labels.dart';
import '../../../data/confirmations/scan_confirmation.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/scan/scan_result.dart';
import '../../../data/supabase/refusal.dart';
import '../../auth/application/auth_controller.dart';
import '../../comments/presentation/dog_comments_section.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../register/application/register_wizard_controller.dart';
import '../../shell/presentation/name_sheet.dart';
import '../application/area_round.dart';
import '../application/scan_controller.dart';
import '../application/pick_ranking.dart';
import '../application/training_choice.dart';
import 'confirm_prompt.dart';
import '../../../core/widgets/busy.dart';

part 'pick_view.dart';

/// A scan's answer, in design C ("the big reveal", Vortex's pick 2026-11-16):
/// your photo across the top, the dog we think it is popping up over its
/// edge, and the name in big type.
///
/// The honesty of the old screen lives on in the words, which are
/// load-bearing (ADR-0019, Principle 5):
///  * `match` is the only state that asserts: "It's Fofo.", highlighted.
///  * `uncertain` asks: "Is it Fofo?", no highlighter.
///  * `uncertain` with more candidates: "A few dogs look like this".
///  * `weak` does not name a dog at all in the headline: "We don't know this
///    one yet", with the closest dog as a footnote.
///
/// [rejectedAction] is an optional extra button on a rejected photo (the
/// on-device check's "Check it anyway", ADR-0025).
class ScanResultView extends StatelessWidget {
  const ScanResultView({
    super.key,
    required this.photo,
    required this.result,
    required this.onReset,
    this.onRetry,
    this.takenAt,
    this.rejectedAction,
    this.onConfirmMeet,
    this.onConfirmPick,
    this.onChoosePlace,
  });

  final Uint8List photo;

  /// When the camera took [photo]. Null for a gallery photo.
  final DateTime? takenAt;
  final ScanResult result;

  /// A saved pick, counted (round 7). Null for a gallery photo.
  final Future<PickAnswer> Function(String dogId, String? scanId)? onConfirmPick;

  /// Scan again at a spot put on the map.
  final VoidCallback? onChoosePlace;
  final VoidCallback onReset;

  /// Scans the same photo again, when some of the dogs around it couldn't be
  /// read.
  final Future<void> Function()? onRetry;
  final Widget? rejectedAction;

  /// "Yes, it's them" on a "Could this be…?" result (ADR-0031). Null hides
  /// the button: a gallery photo can't be a meet, so its scan doesn't ask.
  final Future<MeetSlip?> Function(String dogId, String? scanId)? onConfirmMeet;

  @override
  Widget build(BuildContext context) {
    final dog = result.matchedDog;
    if (result.outcome == ScanOutcome.rejected) {
      final (stamp, title, subtitle) = switch (result.rejectionReason) {
        RejectionReason.noDog => (
          'NO DOG FOUND',
          'We can’t see a dog',
          'We couldn’t find a dog in that photo. Try getting a little closer.',
        ),
        RejectionReason.tooBlurry => (
          'TOO BLURRY',
          'That’s a bit blurry',
          'Hold your phone steady and try again.',
        ),
        RejectionReason.tooSmall => (
          'TOO FAR AWAY',
          'That’s a bit far away',
          'Get closer so the dog fills more of the frame.',
        ),
        _ => (
          'CAN’T READ',
          'We couldn’t read that photo',
          'Try again.',
        ),
      };
      return ScanStampView(
        photo: photo,
        stamp: stamp,
        title: title,
        subtitle: subtitle,
        onReset: onReset,
        extraAction: rejectedAction,
      );
    }
    if (result.round case final round?) {
      return _PickView(
        key: ObjectKey(round),
        photo: photo,
        takenAt: takenAt,
        round: round,
        onReset: onReset,
        onRetry: onRetry,
        onConfirmPick: onConfirmPick,
        onChoosePlace: onChoosePlace,
      );
    }
    // From here on: an answer from a service that doesn't know `pick=1`.
    if (result.outcome == ScanOutcome.noMatch || dog == null) {
      // Two different situations, two different messages (BUG-016). Telling
      // someone "we don't know this one" when the gallery is full and their
      // phone's list is merely stale is a plain falsehood, and it pushes them
      // toward registering a duplicate.
      return result.serviceHadCandidates
          ? ScanStampView(
              photo: photo,
              stamp: 'NOT LOADED',
              alarming: false,
              title: 'Sorry, we couldn’t load the match',
              subtitle: 'We found dogs that might be them but couldn’t load '
                  'their profiles. Check your connection and try again.',
              onReset: onReset,
            )
          : _UnknownDogView(photo: photo, closest: null, onReset: onReset);
    }
    final top = ScanCandidate(
      dog: dog,
      score: result.score,
      nearby: result.nearby,
      rank: result.rank,
      breedAgreement: result.breedAgreement,
    );
    final ticket = result.confirmation;
    return switch (result.outcome) {
      ScanOutcome.weak => _UnknownDogView(
          photo: photo,
          closest: top,
          onReset: onReset,
          ticket: ticket,
        ),
      ScanOutcome.uncertain when result.others.isNotEmpty => _SeveralDogsView(
          photo: photo,
          candidates: [top, ...result.others.take(2)],
          onReset: onReset,
          ticket: ticket,
        ),
      _ => _DogRevealView(
          photo: photo,
          candidate: top,
          confident: result.outcome == ScanOutcome.match,
          onReset: onReset,
          meet: result.meet,
          onConfirmMeet: onConfirmMeet,
          ticket: ticket,
        ),
    };
  }
}

/// A scan that ended without a dog: a rubber stamp across your photo, what
/// happened, and a way to try again. Also used for errors.
class ScanStampView extends StatelessWidget {
  const ScanStampView({
    super.key,
    required this.photo,
    required this.stamp,
    required this.title,
    required this.subtitle,
    required this.onReset,
    this.alarming = true,
    this.extraAction,
  });

  final Uint8List photo;
  final String stamp;
  final String title;
  final String subtitle;
  final VoidCallback onReset;

  /// Red pencil for "your photo has a problem"; muted ink for "ours does".
  final bool alarming;
  final Widget? extraAction;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    return _Reveal(
      builder: (context, beat) => ListView(
        padding: const EdgeInsets.only(bottom: AppSpace.l),
        children: [
          _PhotoHeader(
            photo: photo,
            overlay: Opacity(
              opacity: beat.stamp,
              child: Transform.scale(
                scale: 1.35 - 0.35 * beat.stamp,
                child: _RubberStamp(
                  stamp,
                  color: alarming ? t.redPencil : t.inkMuted,
                ),
              ),
            ),
          ),
          _Body(
            beat: beat,
            children: [
              _Headline(title),
              const SizedBox(height: AppSpace.xs),
              Text(
                subtitle,
                style: theme.textTheme.bodyMedium?.copyWith(color: t.inkMuted),
              ),
              const SizedBox(height: AppSpace.l),
              FilledButton.icon(
                onPressed: onReset,
                icon: Icon(PhosphorIcons.arrowClockwise()),
                label: const Text('Try again'),
              ),
              if (extraAction case final extra?) ...[
                const SizedBox(height: AppSpace.s),
                extra,
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// `match` and single `uncertain`: the big reveal.
class _DogRevealView extends StatelessWidget {
  const _DogRevealView({
    required this.photo,
    required this.candidate,
    required this.confident,
    required this.onReset,
    this.meet,
    this.onConfirmMeet,
    this.ticket,
  });

  final Uint8List photo;
  final ScanCandidate candidate;
  final bool confident;
  final VoidCallback onReset;
  final MeetSlip? meet;
  final Future<MeetSlip?> Function(String dogId, String? scanId)? onConfirmMeet;
  final ConfirmationTicket? ticket;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final dog = candidate.dog;
    final big = theme.textTheme.displayLarge?.copyWith(fontSize: 48, height: 1);

    return _Reveal(
      builder: (context, beat) => ListView(
        padding: const EdgeInsets.only(bottom: AppSpace.l),
        children: [
          _PhotoHeader(
            photo: photo,
            badge: Transform.scale(
              scale: beat.badge,
              child: _DogBadge(dog: dog),
            ),
            side: Opacity(
              opacity: beat.stamp,
              child: _StampLine(
                icon: confident
                    ? PhosphorIcons.checkCircle()
                    : PhosphorIcons.question(),
                text: confident ? 'We know this dog' : 'Looks like a match',
                color: confident ? t.greenInk : t.ink,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.l, AppSpace.m, AppSpace.l, 0),
            child: Opacity(
              opacity: beat.stamp,
              // Only a confident match gets the highlighter: it marks a fact,
              // and a question is not one.
              child: _Said(
                confident ? 'It’s ${dog.name}.' : 'Is it ${dog.name}?',
                child: confident
                  ? Text.rich(
                      TextSpan(children: [
                        const TextSpan(text: 'It’s '),
                        WidgetSpan(
                          alignment: PlaceholderAlignment.baseline,
                          baseline: TextBaseline.alphabetic,
                          child: HighlighterSwipe(
                            active: beat.highlight,
                            seed: 'match-${dog.id}',
                            child: Text('${dog.name}.', style: big),
                          ),
                        ),
                      ]),
                      style: big,
                    )
                  : Text('Is it ${dog.name}?', style: big),
              ),
            ),
          ),
          _Body(
            beat: beat,
            children: [
              Text(
                confident
                    ? 'This is very likely ${dog.name}.'
                    : 'This might be ${dog.name}. Compare the photos to be '
                        'sure.',
                style: theme.textTheme.bodyMedium?.copyWith(color: t.inkMuted),
              ),
              const SizedBox(height: AppSpace.s),
              _ScoreBar(
                score: candidate.score,
                label: confident ? 'MATCH' : 'SIMILAR',
                color: confident ? t.greenInk : t.ink,
              ),
              const SizedBox(height: AppSpace.s),
              _DogFacts(candidate: candidate),
              // The pack board (ADR-0031). Met before, your own dog or a
              // gallery photo: no slip, just the result.
              if (confident && meet != null) ...[
                const SizedBox(height: AppSpace.m),
                MeetSlipCard(meet: meet!, dogName: dog.name),
              ],
              // "Is this Fofo?" (ADR-0036). On an unsure camera scan its
              // "yes" is also the meet; without a receipt, the meet alone.
              if (ticket != null) ...[
                const SizedBox(height: AppSpace.m),
                ConfirmPrompt(
                  candidate: candidate,
                  ticket: ticket!,
                  onConfirmMeet: confident ? null : onConfirmMeet,
                  meetSlip: (m) => MeetSlipCard(meet: m, dogName: dog.name),
                ),
              ] else if (!confident && onConfirmMeet != null) ...[
                const SizedBox(height: AppSpace.m),
                _ConfirmMeet(dog: dog, onConfirm: onConfirmMeet!),
              ],
              const SizedBox(height: AppSpace.l),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _ActionTile(
                        icon: PhosphorIcons.dog(),
                        label: confident ? 'Open page' : 'Compare',
                        filled: true,
                        onTap: () => context.push('/dog/${dog.id}'),
                      ),
                    ),
                    const SizedBox(width: AppSpace.s),
                    Expanded(
                      child: _ActionTile(
                        icon: PhosphorIcons.pencilSimple(),
                        label: 'Comment',
                        onTap: () => showScanComments(context, dog),
                      ),
                    ),
                    const SizedBox(width: AppSpace.s),
                    Expanded(
                      child: _ActionTile(
                        icon: PhosphorIcons.arrowClockwise(),
                        label: 'Scan again',
                        onTap: onReset,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// `uncertain` with more than one candidate: line them up to compare.
class _SeveralDogsView extends StatelessWidget {
  const _SeveralDogsView({
    required this.photo,
    required this.candidates,
    required this.onReset,
    this.ticket,
  });

  final Uint8List photo;
  final List<ScanCandidate> candidates;
  final VoidCallback onReset;
  final ConfirmationTicket? ticket;

  static const _badge = 76.0;
  static const _overlap = 22.0;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final width = _badge + (candidates.length - 1) * (_badge - _overlap);

    return _Reveal(
      builder: (context, beat) => ListView(
        padding: const EdgeInsets.only(bottom: AppSpace.l),
        children: [
          _PhotoHeader(
            photo: photo,
            badgeSize: Size(width, _badge),
            badge: SizedBox(
              width: width,
              height: _badge,
              child: Stack(
                children: [
                  // Best candidate on top, so it is drawn last.
                  for (var i = candidates.length - 1; i >= 0; i--)
                    Positioned(
                      left: i * (_badge - _overlap),
                      child: Transform.scale(
                        scale: _Beat.stagger(beat.t, i),
                        child: _DogBadge(dog: candidates[i].dog, size: _badge),
                      ),
                    ),
                ],
              ),
            ),
            side: Opacity(
              opacity: beat.stamp,
              child: _StampLine(
                icon: PhosphorIcons.question(),
                text: 'A few look alike',
                color: t.ink,
              ),
            ),
          ),
          _Body(
            beat: beat,
            children: [
              const _Headline('A few dogs look like this'),
              const SizedBox(height: AppSpace.xs),
              Text(
                'None is a sure match. Open one to compare.',
                style: theme.textTheme.bodyMedium?.copyWith(color: t.inkMuted),
              ),
              const SizedBox(height: AppSpace.m),
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: t.ink)),
                ),
                child: Column(
                  children: [
                    for (final c in candidates) _CandidateRow(candidate: c),
                  ],
                ),
              ),
              if (ticket != null) ...[
                const SizedBox(height: AppSpace.m),
                ConfirmPrompt(candidate: candidates.first, ticket: ticket!),
              ],
              const SizedBox(height: AppSpace.m),
              Text(
                'None of them? Register this dog so they’re recognised next '
                'time.',
                style: theme.textTheme.bodyMedium?.copyWith(color: t.inkMuted),
              ),
              const SizedBox(height: AppSpace.s),
              _registerButton(context),
              const SizedBox(height: AppSpace.s),
              _scanAgainButton(onReset),
            ],
          ),
        ],
      ),
    );
  }
}

/// `weak` and the empty gallery: nobody we can name. When the service still
/// had a closest dog it goes in a footnote, never in the headline.
class _UnknownDogView extends StatelessWidget {
  const _UnknownDogView({
    required this.photo,
    required this.closest,
    required this.onReset,
    this.ticket,
  });

  final Uint8List photo;
  final ScanCandidate? closest;
  final VoidCallback onReset;
  final ConfirmationTicket? ticket;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodyMedium?.copyWith(color: t.inkMuted);

    return _Reveal(
      builder: (context, beat) => ListView(
        padding: const EdgeInsets.only(bottom: AppSpace.l),
        children: [
          _PhotoHeader(
            photo: photo,
            badge: Transform.scale(
              scale: beat.badge,
              child: const _UnknownBadge(),
            ),
            side: Opacity(
              opacity: beat.stamp,
              child: _StampLine(
                icon: PhosphorIcons.dog(),
                text: 'Not on file yet',
                color: t.inkMuted,
              ),
            ),
          ),
          _Body(
            beat: beat,
            children: [
              const SizedBox(height: AppSpace.s),
              const _Headline('We don’t know this one yet'),
              const SizedBox(height: AppSpace.xs),
              Text('Register them so others can find them.', style: quiet),
              if (closest case final c?) ...[
                const SizedBox(height: AppSpace.m),
                Semantics(
                  container: true,
                  button: true,
                  child: InkWell(
                    onTap: () => context.push('/dog/${c.dog.id}'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: t.rule)),
                      ),
                      child: Row(
                        children: [
                          DogPhoto(dog: c.dog, size: 40, borderRadius: 2),
                          const SizedBox(width: AppSpace.s),
                          Expanded(
                            child: Text.rich(
                              TextSpan(children: [
                                const TextSpan(text: 'Closest we have is '),
                                TextSpan(
                                  text: c.dog.name,
                                  style: TextStyle(color: t.ink),
                                ),
                                if (_percent(c.score) case final pct?)
                                  TextSpan(text: ' ($pct% similar)'),
                                const TextSpan(text: ', probably not them.'),
                              ]),
                              style: quiet,
                            ),
                          ),
                        ],
                      ),
                  ),
                  ),
                ),
                if (ticket != null) ...[
                  const SizedBox(height: AppSpace.s),
                  ConfirmPrompt(candidate: c, ticket: ticket!),
                ],
              ],
              const SizedBox(height: AppSpace.l),
              _registerButton(context),
              if (closest case final c?) ...[
                const SizedBox(height: AppSpace.s),
                OutlinedButton(
                  onPressed: () => context.push('/dog/${c.dog.id}'),
                  child: Text('See ${c.dog.name}'),
                ),
              ],
              const SizedBox(height: AppSpace.s),
              _scanAgainButton(onReset),
            ],
          ),
        ],
      ),
    );
  }
}

/// Comments on the scanned dog, in a sheet over the result, so leaving a note
/// about a dog you just met doesn't take you away from the scan.
Future<void> showScanComments(BuildContext context, Dog dog) {
  return showSpringSheet<void>(
    context: context,
    heightFactor: 0.85,
    builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(
              AppSpace.l, 0, AppSpace.l, AppSpace.l),
          children: [
            Heading(Text(dog.name,
                style: Theme.of(context).textTheme.headlineMedium)),
            DogCommentsSection(dogId: dog.id, readOnly: dog.isArchived),
          ],
        ),
  );
}

// ---------------------------------------------------------------------------
// Pieces

int? _percent(double? score) =>
    score == null ? null : ((score * 100).round()).clamp(0, 100);

Widget _registerButton(BuildContext context) => FilledButton.icon(
      onPressed: () => context.push('/register'),
      icon: Icon(PhosphorIcons.heart()),
      label: const Text('Register this dog'),
    );

Widget _scanAgainButton(VoidCallback onReset) => OutlinedButton.icon(
      onPressed: onReset,
      icon: Icon(PhosphorIcons.arrowClockwise()),
      label: const Text('Scan another dog'),
    );

/// Your photo, full width, with an optional [badge] hanging half over its
/// bottom edge (and [side] next to the badge, below the photo) or an
/// [overlay] centred on it.
class _PhotoHeader extends StatelessWidget {
  const _PhotoHeader({
    required this.photo,
    this.badge,
    this.badgeSize = const Size.square(_DogBadge.defaultSize),
    this.side,
    this.overlay,
  });

  final Uint8List photo;
  final Widget? badge;
  final Size badgeSize;
  final Widget? side;
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final hang = badgeSize.height / 2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: Image.memory(
                photo,
                cacheWidth: decodeWidth(context),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                semanticLabel: 'The photo you just took',
                errorBuilder: (_, _, _) => ColoredBox(color: t.raised),
              ),
            ),
            if (overlay case final o?) Positioned.fill(child: Center(child: o)),
            if (badge case final b?)
              Positioned(left: AppSpace.l, bottom: -hang, child: b),
          ],
        ),
        if (badge != null)
          Padding(
            padding: EdgeInsets.only(
              left: AppSpace.l + badgeSize.width + AppSpace.s,
              right: AppSpace.l,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: hang),
              child: Align(
                alignment: Alignment.centerLeft,
                child: side ?? const SizedBox.shrink(),
              ),
            ),
          ),
      ],
    );
  }
}

/// The dog on file, in a round mount.
class _DogBadge extends StatelessWidget {
  const _DogBadge({required this.dog, this.size = defaultSize});

  static const defaultSize = 116.0;

  final Dog dog;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final ring = size * 0.045;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: t.mount,
        boxShadow: const [
          BoxShadow(
              color: Color(0x80000000), blurRadius: 18, offset: Offset(0, 6)),
        ],
      ),
      padding: EdgeInsets.all(ring),
      child: ClipOval(
        child: Semantics(
          container: true,
          label: '${dog.name}’s photo on file',
          image: true,
          child: DogPhoto(dog: dog, size: size - ring * 2, borderRadius: 0),
        ),
      ),
    );
  }
}

/// The empty mount for a dog we don't have: a dashed circle and a question.
class _UnknownBadge extends StatelessWidget {
  const _UnknownBadge();

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    const size = _DogBadge.defaultSize;
    return CustomPaint(
      painter: _DashedCirclePainter(color: t.inkMuted, fill: t.paper),
      child: SizedBox.square(
        dimension: size,
        child: Center(
          child: Text(
            '?',
            semanticsLabel: '',
            style: Theme.of(context)
                .textTheme
                .displayLarge
                ?.copyWith(fontSize: 56, color: t.inkMuted),
          ),
        ),
      ),
    );
  }
}

class _DashedCirclePainter extends CustomPainter {
  const _DashedCirclePainter({required this.color, required this.fill});

  final Color color;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawOval(rect.deflate(1), Paint()..color = fill);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    const dashes = 28;
    const sweep = 2 * math.pi / dashes;
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect.deflate(2), i * sweep, sweep * 0.55, false, stroke);
    }
  }

  @override
  bool shouldRepaint(_DashedCirclePainter old) =>
      old.color != color || old.fill != fill;
}

/// "✓ WE KNOW THIS DOG": the verdict in mono capitals, next to the badge.
class _StampLine extends StatelessWidget {
  const _StampLine({
    required this.icon,
    required this.text,
    required this.color,
  });

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: AppSpace.xs),
        Flexible(
          child: Text(
            text.toUpperCase(),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontSize: 12,
                  letterSpacing: 1.5,
                  color: color,
                ),
          ),
        ),
      ],
    );
  }
}

/// A rubber stamp, slightly crooked, over a photo that didn't work.
class _RubberStamp extends StatelessWidget {
  const _RubberStamp(this.text, {required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Transform.rotate(
      angle: -9 * math.pi / 180,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: t.paper.withValues(alpha: 0.78),
          border: Border.all(color: color, width: 3),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                letterSpacing: 3,
                color: color,
              ),
        ),
      ),
    );
  }
}

/// The similarity score as 20 ticks and a number. It is the service's own
/// score for this dog, shown as it was before the redesign ("74% match").
class _ScoreBar extends StatelessWidget {
  const _ScoreBar({
    required this.score,
    required this.label,
    required this.color,
  });

  final double? score;
  final String label;
  final Color color;

  static const _ticks = 20;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final pct = _percent(score);
    if (pct == null) return const SizedBox.shrink();
    final filled = (pct / 100 * _ticks).round();
    final mono = Theme.of(context)
        .textTheme
        .labelMedium
        ?.copyWith(fontSize: 12, color: t.inkMuted);
    return Semantics(
      label: '$pct% ${label.toLowerCase()}',
      excludeSemantics: true,
      child: Row(
        children: [
          Text(label, style: mono?.copyWith(letterSpacing: 1)),
          const SizedBox(width: AppSpace.s),
          Expanded(
            child: SizedBox(
              height: 12,
              child: Row(
                children: [
                  for (var i = 0; i < _ticks; i++)
                    Expanded(
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        color: i < filled ? color : t.faint,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: AppSpace.s),
          Text('$pct%', style: mono?.copyWith(color: color)),
        ],
      ),
    );
  }
}

/// ID tag, then breed and "seen around here" as an entry line.
class _DogFacts extends StatelessWidget {
  const _DogFacts({required this.candidate});

  final ScanCandidate candidate;

  @override
  Widget build(BuildContext context) {
    final dog = candidate.dog;
    return Wrap(
      spacing: AppSpace.s,
      runSpacing: AppSpace.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IdTag(dog.id),
        EntryLine(parts: [
          // Estimate voice unless the registrant confirmed it themselves.
          if (dog.breed case final breed?)
            breed.confirmed
                ? breedDisplayName(breed.label)
                : breedGuessText(breed.label),
          // Only when the service positively confirmed it: a null `nearby`
          // means nobody knew, and silence is the honest rendering (ADR-0008).
          if (candidate.nearby == true) 'Usually seen around here',
        ]),
      ],
    );
  }
}

/// One of several candidates: photo, name, similarity, breed.
class _CandidateRow extends StatelessWidget {
  const _CandidateRow({required this.candidate});

  final ScanCandidate candidate;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final dog = candidate.dog;
    final pct = _percent(candidate.score);
    return Semantics(
      container: true,
      button: true,
      child: InkWell(
        onTap: () => context.push('/dog/${dog.id}'),
        child: Container(
          constraints: const BoxConstraints(minHeight: 88),
          padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: t.rule)),
          ),
          child: Row(
            children: [
              DogPhoto(dog: dog, size: 64, borderRadius: 2),
              const SizedBox(width: AppSpace.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(dog.name,
                        style: theme.textTheme.headlineMedium
                            ?.copyWith(fontSize: 26)),
                    const SizedBox(height: 4),
                    EntryLine(parts: [
                      if (pct != null) '$pct% similar',
                      if (dog.breed case final breed?)
                        breed.confirmed
                            ? breedDisplayName(breed.label)
                            : 'Mostly ${breedDisplayName(breed.label)}',
                      if (candidate.nearby == true) 'Seen around here',
                    ]),
                  ],
                ),
              ),
              PencilGlyphIcon(
                PencilGlyph.chevron,
                size: 18,
                seed: 'result-row',
                color: t.inkMuted,
              ),
            ],
          ),
      ),
      ),
    );
  }
}

/// A big square action under the reveal.
class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.filled = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final fg = filled ? t.onInk : t.ink;
    return Semantics(
      container: true,
      button: true,
      child: Material(
        color: filled ? t.ink : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
          side: filled ? BorderSide.none : BorderSide(color: t.rule),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 84),
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.xs),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 24, color: fg),
                const SizedBox(height: AppSpace.xs),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: fg,
                        fontWeight: filled ? FontWeight.w600 : FontWeight.w500,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// A heading the phone says by itself when it comes on screen. A result takes
/// the place of the wait on the same page, where nothing else would tell
/// somebody who can't see it.
class _Said extends StatelessWidget {
  const _Said(this.words, {required this.child});

  final String words;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        header: true,
        liveRegion: true,
        label: words,
        excludeSemantics: true,
        child: child,
      );
}

/// A result's headline.
class _Headline extends StatelessWidget {
  const _Headline(this.words);

  final String words;

  @override
  Widget build(BuildContext context) => _Said(
        words,
        child: Text(words, style: Theme.of(context).textTheme.headlineMedium),
      );
}

/// The content under the photo, fading and rising in after the badge.
class _Body extends StatelessWidget {
  const _Body({required this.beat, required this.children});

  final _Beat beat;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: beat.body,
      child: Transform.translate(
        offset: Offset(0, 12 * (1 - beat.body)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.l, AppSpace.s, AppSpace.l, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }
}

/// The reveal's clock: one 900 ms run on first show, finished at once when
/// the platform has animations off (Reduce Motion).
class _Reveal extends StatefulWidget {
  const _Reveal({required this.builder});

  final Widget Function(BuildContext context, _Beat beat) builder;

  static const duration = Duration(milliseconds: 900);

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: _Reveal.duration);
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, _) => widget.builder(context, _Beat(_c.value)),
      );
}

/// Where each part of the reveal is at time [t] (0..1).
class _Beat {
  const _Beat(this.t);

  final double t;

  static double _seg(double t, double a, double b, [Curve c = Curves.easeOut]) =>
      c.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

  /// The badge pops up with a little overshoot.
  double get badge => _seg(t, 0, 0.45, Curves.easeOutBack);

  /// Several badges pop up one after another.
  static double stagger(double t, int i) =>
      _seg(t, i * 0.12, 0.45 + i * 0.12, Curves.easeOutBack);

  double get stamp => _seg(t, 0.3, 0.55);
  bool get highlight => t >= 0.55;
  double get body => _seg(t, 0.45, 0.9);
}


/// What a meet earned, under the scan's answer: "+15 · You're the first to
/// meet Biscuit". A slip of paper with the points in green ink.
class MeetSlipCard extends StatelessWidget {
  const MeetSlipCard({super.key, required this.meet, required this.dogName});

  final MeetSlip meet;
  final String dogName;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      label: '${meet.points} points on the pack board',
      child: Container(
        padding: const EdgeInsets.all(AppSpace.m),
        decoration: BoxDecoration(
          color: t.raised,
          border: Border(left: BorderSide(color: t.greenInk, width: 3)),
        ),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Text(
                '+${meet.points}',
                style: text.headlineMedium?.copyWith(color: t.greenInk),
              ),
            ),
            const SizedBox(width: AppSpace.m),
            Expanded(
              child: Text(
                meet.first
                    ? 'You’re the first to meet $dogName'
                    : 'You met $dogName',
                style: text.bodyMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Yes, it's Moti" on an unsure result: the person vouches for the match the
/// service only suggested, and it becomes a meet (ADR-0031).
class _ConfirmMeet extends StatefulWidget {
  const _ConfirmMeet({required this.dog, required this.onConfirm});

  final Dog dog;
  final Future<MeetSlip?> Function(String dogId, String? scanId) onConfirm;

  @override
  State<_ConfirmMeet> createState() => _ConfirmMeetState();
}

class _ConfirmMeetState extends State<_ConfirmMeet> {
  bool _busy = false;
  bool _done = false;
  bool _failed = false;
  MeetSlip? _meet;

  Future<void> _confirm() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      // No receipt, so no scan id to name.
      final meet = await widget.onConfirm(widget.dog.id, null);
      if (!mounted) return;
      setState(() {
        _meet = meet;
        _done = true;
      });
    } on Exception {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final meet = _meet;
    if (_done) {
      return meet != null
          ? MeetSlipCard(meet: meet, dogName: widget.dog.name)
          : Text(
              'Thanks. No points for this one.',
              style: text.bodyMedium?.copyWith(color: t.inkMuted),
            );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AsyncButton.outlined(
          onPressed: _busy ? null : _confirm,
          icon: Icon(PhosphorIcons.checkCircle(), size: 18),
          child: Text('Yes, it’s ${widget.dog.name}'),
        ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.xs),
            child: Text(
              'We couldn’t reach Snoutbook. Try again.',
              style: text.bodySmall?.copyWith(color: t.redPencil),
            ),
          ),
      ],
    );
  }
}
