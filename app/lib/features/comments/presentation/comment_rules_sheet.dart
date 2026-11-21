import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/snout_tokens.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/application/auth_controller.dart';
import '../application/comments_controller.dart';
import '../../../core/widgets/spring_sheet.dart';

/// Contact for problems with comments. Also in the privacy policy and the App
/// Store listing (App Store guideline 1.2 asks for published contact details).
const kCommentsContactEmail = 'viraajrandhawa27@gmail.com';

/// Shows the comment rules before someone's first comment, and again once a
/// year ([kCommentRulesValidFor]), and returns whether they agreed. Asks per uid
/// on this device.
Future<bool> ensureCommentRulesAgreed(BuildContext context, WidgetRef ref) async {
  final user = ref.read(currentUserProvider);
  if (user == null) return false;
  final store = ref.read(commentRulesStoreProvider);
  final now = ref.read(clockProvider)();
  if (commentRulesStillAgreed(await store.agreedAt(user.uid), now)) return true;
  if (!context.mounted) return false;
  final agreed = await showSpringSheet<bool>(
        context: context,
        builder: (_, _) => const CommentRulesSheet(),
      ) ??
      false;
  if (agreed) await store.recordAgreement(user.uid, now);
  return agreed;
}

/// The comment rules (ADR-0021). Required by App Store guideline 1.2 for
/// user-generated content: people agree to terms before they post.
///
/// The dog-safety rule is not decoration: the app itself never tells anyone a
/// street dog is safe (Principle 2), and comments must not do it either.
class CommentRulesSheet extends StatelessWidget {
  const CommentRulesSheet({super.key});

  static const rules = <String>[
    'Be kind to people, even when you disagree.',
    'No abuse, slurs, threats or spam.',
    'Don’t post anyone’s phone number, address or other personal details, '
        'including your own.',
    'Don’t tell people a dog is safe. Share your own experience instead.',
    'Anyone can report a comment. We review every report and remove comments '
        'that break these rules.',
    'Press and hold a comment to report it or to block the person who wrote '
        'it.',
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final body = text.bodyMedium?.copyWith(color: context.snout.inkMuted, height: 1.4);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.l, AppSpace.l, AppSpace.l, AppSpace.m),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Before you comment', style: text.headlineMedium),
              const SizedBox(height: AppSpace.m),
              for (final rule in rules)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.s),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('•  ', style: body),
                      Expanded(child: Text(rule, style: body)),
                    ],
                  ),
                ),
              const SizedBox(height: AppSpace.xs),
              Text('Questions or problems? Write to $kCommentsContactEmail',
                  style: body),
              const SizedBox(height: AppSpace.xs),
              Text('We show these rules again once a year.', style: body),
              const SizedBox(height: AppSpace.l),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('I agree'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Not now'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
