import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../theme/notebook_type.dart';
import '../../theme/snout_tokens.dart';

/// An empty or error state: a serif italic note (empty states only), a body
/// line, and an optional action. No emoji, no card.
class NotebookMessage extends StatelessWidget {
  const NotebookMessage({
    required this.title,
    required this.subtitle,
    this.action,
    this.error = false,
    super.key,
  });

  final String title;
  final String subtitle;
  final Widget? action;

  /// Error states show the red-pencil mark instead of the plain note.
  final bool error;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error) ...[
              Icon(PhosphorIcons.warning(), color: t.redPencil, size: 32),
              const SizedBox(height: 12),
              Text(title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge
                      ?.copyWith(color: t.redPencil)),
            ] else
              Text(title,
                  textAlign: TextAlign.center,
                  style: notebookNote(t)),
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
        ),
      ),
    );
  }
}
