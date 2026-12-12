import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../data/confirmations/scan_confirmation.dart';
import '../../../data/scan/scan_result.dart';
import '../../auth/application/auth_controller.dart';
import '../../../core/widgets/busy.dart';

/// "Is this Fofo? Yes / No" under the top row of a scan (ADR-0036 §6). Asked
/// once per scan. No answer here
/// teaches Snoutbook (ADR-0040); a "yes" about someone else's dog is reviewed. On an unsure camera scan, "yes" is also the meet
/// (ADR-0031), so [onConfirmMeet] runs with it.
class ConfirmPrompt extends ConsumerStatefulWidget {
  const ConfirmPrompt({
    super.key,
    required this.candidate,
    required this.ticket,
    this.onConfirmMeet,
    this.meetSlip,
  });

  final ScanCandidate candidate;
  final ConfirmationTicket ticket;
  final Future<MeetSlip?> Function(String dogId, String? scanId)? onConfirmMeet;

  /// Draws the slip a confirmed meet earned (the result view's MeetSlipCard).
  final Widget Function(MeetSlip meet)? meetSlip;

  @override
  ConsumerState<ConfirmPrompt> createState() => _ConfirmPromptState();
}

/// What each answered scan said back, so the question isn't asked again when
/// the row scrolls away and back (the doc id is the scanId: a second write
/// would be refused anyway).
final _answered = <String, _Answer>{};

class _Answer {
  const _Answer(this.text, [this.meet]);
  final String text;
  final MeetSlip? meet;
}

/// Set once the first-time note has been read and accepted.
const kConfirmNoteSeenKey = 'confirmNoteSeen';

class _ConfirmPromptState extends ConsumerState<ConfirmPrompt> {
  bool _busy = false;
  bool _failed = false;

  /// The answer being sent was "yes".
  bool _sendingYes = false;

  Future<void> _answer(bool yes) async {
    final me = ref.read(currentUserProvider);
    if (me == null) return;
    final dog = widget.candidate.dog;
    if (yes && !await _noteAccepted(dog.name)) return;
    if (!mounted) return;
    setState(() {
      _busy = true;
      _sendingYes = yes;
      _failed = false;
    });
    try {
      await ref.read(confirmationRepositoryProvider).answer(
            uid: me.uid,
            dog: dog,
            yes: yes,
            ticket: widget.ticket,
            rank: widget.candidate.rank ?? 0,
            score: widget.candidate.score ?? 0,
            breedAgreement: widget.candidate.breedAgreement,
          );
      MeetSlip? meet;
      if (yes && widget.onConfirmMeet != null) {
        // The confirmation is saved; a meet that fails costs only the points.
        try {
          meet = await widget.onConfirmMeet!(dog.id, widget.ticket.scanId);
        } on Exception {
          meet = null;
        }
      }
      final text = !yes
          ? 'Thanks for telling us.'
          : dog.registeredBy == me.uid
              ? 'Thanks.'
              : 'Thanks. Sent for review.';
      _answered[widget.ticket.scanId] = _Answer(text, meet);
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The first "yes" explains what it does; later ones go straight through.
  Future<bool> _noteAccepted(String name) async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(kConfirmNoteSeenKey) == true) return true;
    } on Object {
      prefs = null;
    }
    if (!mounted) return false;
    final ok = await showSpringSheet<bool>(
      context: context,
      builder: (context, scroll) => ConfirmNote(scroll: scroll, name: name),
    );
    if (ok != true) return false;
    try {
      await prefs?.setBool(kConfirmNoteSeenKey, true);
    } on Object {
      // Seeing the note twice is harmless.
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    // Kept alive here: a bare read in _answer would find auth still loading.
    ref.watch(currentUserProvider);
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final done = _answered[widget.ticket.scanId];
    if (done != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (done.meet case final meet? when widget.meetSlip != null) ...[
            widget.meetSlip!(meet),
            const SizedBox(height: AppSpace.s),
          ],
          Text(done.text, style: text.bodyMedium?.copyWith(color: t.inkMuted)),
        ],
      );
    }
    final name = widget.candidate.dog.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Is this $name?', style: text.titleMedium),
        const SizedBox(height: AppSpace.xs),
        Row(
          children: [
            Expanded(
              child: AsyncButton.outlined(
                busy: _busy && _sendingYes,
                ownSpinner: false, // the first "yes" explains itself
                onPressed: _busy ? null : () => _answer(true),
                icon: Icon(PhosphorIcons.checkCircle(), size: 18),
                child: const Text('Yes'),
              ),
            ),
            const SizedBox(width: AppSpace.s),
            Expanded(
              child: AsyncButton.outlined(
                onPressed: _busy ? null : () => _answer(false),
                icon: Icon(PhosphorIcons.x(), size: 18),
                child: const Text('No'),
              ),
            ),
          ],
        ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.xs),
            child: Text(
              'Couldn’t save that.',
              style: text.bodySmall?.copyWith(color: t.redPencil),
            ),
          ),
      ],
    );
  }
}

/// The first-time note: what a "yes" keeps and who sees it. The same facts as
/// the Privacy Policy, clauses 7.8 to 7.12.
class ConfirmNote extends StatelessWidget {
  const ConfirmNote({super.key, required this.scroll, required this.name});

  final ScrollController scroll;
  final String name;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return ListView(
      controller: scroll,
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(AppSpace.l, 0, AppSpace.l, AppSpace.l),
      children: [
        Text('Before you say yes', style: text.headlineMedium),
        const SizedBox(height: AppSpace.s),
        Text(
          'We keep this crop of the dog until Snoutbook has checked it, and '
          'don’t use it to teach Snoutbook. $name’s owner never sees who sent '
          'it. It’s never sold or used for ads.',
          style: text.bodyMedium?.copyWith(color: t.inkMuted),
        ),
        const SizedBox(height: AppSpace.l),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text('Yes, it’s $name'),
        ),
        const SizedBox(height: AppSpace.s),
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
