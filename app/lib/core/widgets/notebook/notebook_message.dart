import 'package:flutter/material.dart';
import '../../icons/phosphor_icons.dart';

import '../../theme/notebook_type.dart';
import '../../theme/snout_tokens.dart';
import '../announced.dart';
import '../heading.dart';
import 'pencil_paw.dart';

/// An empty or error state: a serif italic note (empty states only), a body
/// line, and an optional action. No emoji, no card. [paw] adds a pencil paw
/// doodle above an empty state (R9-10).
class NotebookMessage extends StatelessWidget {
  const NotebookMessage({
    required this.title,
    required this.subtitle,
    this.action,
    this.error = false,
    this.paw = false,
    super.key,
  });

  final String title;
  final String subtitle;
  final Widget? action;

  /// Error states show the red-pencil mark instead of the plain note.
  final bool error;

  /// A pencil paw above the note; empty states only, never on an error.
  final bool paw;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ReadApart(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error) ...[
              Icon(PhosphorIcons.warning(), color: t.redPencil, size: 32),
              const SizedBox(height: 12),
              Announced(Text(title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge
                      ?.copyWith(color: t.redPencil))),
            ] else ...[
              if (paw) ...[
                PencilPaw(seed: 'paw-$title'),
                const SizedBox(height: 14),
              ],
              Text(title,
                  textAlign: TextAlign.center,
                  style: notebookNote(t)),
            ],
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(color: t.inkMuted),
            ),
            if (action != null) ...[
              const SizedBox(height: 22),
              action!,
            ],
          ],
        )),
      ),
    );
  }
}
