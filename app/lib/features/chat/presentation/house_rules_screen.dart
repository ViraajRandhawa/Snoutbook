import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';

/// HOUSE RULES / CODE OF CONDUCT (S-14).
///
/// Required by ADR-0018's moderation floor and by both app stores for a UGC
/// surface. Reachable from every chat screen. The copy is deliberately plain —
/// a code of conduct written in legalese is a code of conduct nobody reads.
///
/// The safety rule is not decoration: [Principle 2] forbids the *product* from
/// telling anyone a specific street dog is safe, and a chat surface where users
/// do it to each other routes around that principle.
class HouseRulesScreen extends StatelessWidget {
  const HouseRulesScreen({super.key});

  static const _rules = <(String, String, String)>[
    (
      '🤝',
      'Be kind first',
      'Everyone here is trying to look after a dog. Assume they mean well, '
          'even when they’re wrong.',
    ),
    (
      '⚠️',
      'Never call a dog safe for someone else',
      'You can’t know how a dog will be with a stranger, on a different day, '
          'in a different street. Share what happened to you — not a promise '
          'about what will happen to them.',
    ),
    (
      '🩺',
      'Vets over guesses',
      'A sick or injured dog needs a vet or an ABC/rescue group, not a thread. '
          'Say what you saw; don’t diagnose.',
    ),
    (
      '🔒',
      'Keep private things private',
      'Don’t post anyone’s address, phone number, or photo without them saying '
          'yes — including your own. Anyone in the room can read it.',
    ),
    (
      '🚫',
      'No harassment, hate, or spam',
      'No pile-ons, no slurs, no selling. This is a small room, not a platform.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('House rules')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.xl),
          children: [
            Text('How we talk here', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 6),
            Text(
              'Paw Pack Chats is the one place in Snoutbook where people talk to '
              'people. That makes it the one place people can get hurt — so it '
              'has rules.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: AppColors.mocha, height: 1.4),
            ),
            const SizedBox(height: AppSpace.l),
            for (final (emoji, title, body) in _rules) ...[
              _RuleCard(emoji: emoji, title: title, body: body),
              const SizedBox(height: 12),
            ],
            const SizedBox(height: AppSpace.s),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.honeySoft,
                borderRadius: BorderRadius.circular(AppRadius.card),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('If something goes wrong',
                      style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    'Press and hold any message to report it or block whoever '
                    'sent it. Blocking hides them from you and never tells '
                    'them. Reports go to a real person who reads them by hand — '
                    'so give it a little time.',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: AppColors.cocoa, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RuleCard extends StatelessWidget {
  const _RuleCard({
    required this.emoji,
    required this.title,
    required this.body,
  });

  final String emoji;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(emoji, style: const TextStyle(fontSize: 22)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    body,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: AppColors.mocha, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
