import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../data/comments/dog_comment.dart';
import '../../auth/application/auth_controller.dart';
import '../application/comment_filter.dart';
import '../application/comments_controller.dart';
import 'comment_rules_sheet.dart';
import 'report_sheet.dart';

/// Comments at the bottom of a dog profile (F-016, ADR-0021).
///
/// Comments replace chat: talk stays attached to a dog, which is the thing
/// people here have in common. Press and hold a comment to delete your own, or
/// to report or block someone else.
class DogCommentsSection extends ConsumerStatefulWidget {
  const DogCommentsSection({super.key, required this.dogId});

  final String dogId;

  @override
  ConsumerState<DogCommentsSection> createState() => _DogCommentsSectionState();
}

class _DogCommentsSectionState extends ConsumerState<DogCommentsSection> {
  final _input = TextEditingController();
  bool _posting = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    if (_input.text.trim().isEmpty || _posting) return;
    final agreed = await ensureCommentRulesAgreed(context, ref);
    if (!agreed || !mounted) return;
    setState(() {
      _posting = true;
      _error = null;
    });
    final result =
        await ref.read(commentsControllerProvider(widget.dogId)).post(_input.text);
    if (!mounted) return;
    setState(() => _posting = false);
    switch (result) {
      case PostResult.posted:
        _input.clear();
        FocusScope.of(context).unfocus();
      case PostResult.filtered:
        setState(() => _error = kFilteredCommentMessage);
      case PostResult.failed:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sorry, your comment didn’t go through. Try again.')),
        );
      case PostResult.invalid:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final me = ref.watch(currentUserProvider);
    final comments = ref.watch(visibleCommentsProvider(widget.dogId));
    final quiet =
        theme.textTheme.bodyMedium?.copyWith(color: AppColors.mocha);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpace.l),
        Text('Comments', style: theme.textTheme.titleMedium),
        const SizedBox(height: AppSpace.s),
        comments.when(
          loading: () => const Column(
            children: [
              SkeletonBlock(height: 14),
              SizedBox(height: AppSpace.s),
              SkeletonBlock(height: 14, width: 200),
              SizedBox(height: AppSpace.l),
              SkeletonBlock(height: 14),
              SizedBox(height: AppSpace.s),
              SkeletonBlock(height: 14, width: 140),
            ],
          ),
          error: (_, _) => Text('Sorry, we couldn’t load comments.', style: quiet),
          data: (list) => list.isEmpty
              ? Text('No comments yet.', style: quiet)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final c in list)
                      _CommentTile(
                        comment: c,
                        dogId: widget.dogId,
                        isMine: me != null && c.authorId == me.uid,
                        canAct: me != null,
                      ),
                  ],
                ),
        ),
        if (me != null) ...[
          const SizedBox(height: AppSpace.s),
          TextField(
            controller: _input,
            minLines: 1,
            maxLines: 4,
            maxLength: kMaxCommentLength,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              hintText: 'Add a comment',
              errorText: _error,
              errorMaxLines: 2,
              counterText: '',
              suffixIcon: IconButton(
                tooltip: 'Post',
                icon: const Icon(Icons.send_rounded),
                onPressed: _posting ? null : _post,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

enum _CommentAction { delete, report, block }

class _CommentTile extends ConsumerWidget {
  const _CommentTile({
    required this.comment,
    required this.dogId,
    required this.isMine,
    required this.canAct,
  });

  final DogComment comment;
  final String dogId;
  final bool isMine;

  /// False while signed out: there is nobody to act as.
  final bool canAct;

  String get _name => comment.authorName ?? 'A neighbour';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final quiet = text.bodySmall?.copyWith(color: AppColors.mocha);
    return InkWell(
      onLongPress: comment.isDeleted || !canAct
          ? null
          : () => _showActions(context, ref),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
        child: comment.isDeleted
            ? Text('Comment deleted.',
                style: quiet?.copyWith(fontStyle: FontStyle.italic))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(text: _name, style: text.labelLarge),
                      TextSpan(
                          text: '  ${commentDateLabel(comment.createdAt)}',
                          style: quiet),
                    ]),
                  ),
                  const SizedBox(height: 2),
                  Text(comment.body,
                      style: text.bodyMedium?.copyWith(height: 1.4)),
                ],
              ),
      ),
    );
  }

  Future<void> _showActions(BuildContext context, WidgetRef ref) async {
    final action = await showModalBottomSheet<_CommentAction>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            if (isMine)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded,
                    color: AppColors.danger),
                title: const Text('Delete comment'),
                subtitle: const Text('It’ll show as deleted.'),
                onTap: () => Navigator.pop(sheetContext, _CommentAction.delete),
              )
            else ...[
              ListTile(
                leading:
                    const Icon(Icons.flag_outlined, color: AppColors.danger),
                title: const Text('Report comment'),
                onTap: () => Navigator.pop(sheetContext, _CommentAction.report),
              ),
              if (comment.authorId != null)
                ListTile(
                  leading:
                      const Icon(Icons.block_rounded, color: AppColors.mocha),
                  title: Text('Block $_name'),
                  subtitle: const Text(
                      'You won’t see their comments, and they won’t be told.'),
                  onTap: () =>
                      Navigator.pop(sheetContext, _CommentAction.block),
                ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    final controller = ref.read(commentsControllerProvider(dogId));
    switch (action) {
      case _CommentAction.report:
        await reportWithReason(
            context, (reason) => controller.report(comment, reason));
      case _CommentAction.delete:
        final ok = await controller.deleteOwn(comment.id);
        if (!ok && context.mounted) {
          _say(context, 'Sorry, we couldn’t delete your comment. Try again.');
        }
      case _CommentAction.block:
        final ok = await controller.block(comment.authorId!);
        if (context.mounted) {
          _say(
            context,
            ok
                ? 'Blocked. You won’t see their comments.'
                : 'Sorry, that didn’t work. Try again.',
          );
        }
    }
  }

  static void _say(BuildContext context, String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
}

const _months = <String>[
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "13 Nov", or "13 Nov 2025" outside the current year. "Just now" before the
/// server has stamped the comment.
String commentDateLabel(DateTime? at, {DateTime? now}) {
  if (at == null) return 'Just now';
  final local = at.toLocal();
  final current = (now ?? DateTime.now()).toLocal();
  final day = '${local.day} ${_months[local.month - 1]}';
  return local.year == current.year ? day : '$day ${local.year}';
}
