import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/state/told.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/not_loaded.dart';
import '../../../core/widgets/notebook/notebook_objects.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../data/comments/comments_repository.dart'
    show dogCommentsProvider;
import '../../../data/comments/dog_comment.dart';
import '../../../data/dogs/dog_repository.dart' show newDogId;
import '../../../data/users/username_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../application/comment_filter.dart';
import '../application/comments_controller.dart';
import 'comment_rules_sheet.dart';
import 'report_sheet.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../core/widgets/busy.dart';
import '../../auth/presentation/account_sheet.dart';
import '../../auth/application/signed_out.dart';
import '../../../core/format/text_limits.dart';
import '../../../core/widgets/field_name.dart';

/// Comments at the bottom of a dog profile (F-016, ADR-0021).
///
/// Comments replace chat: talk stays attached to a dog, which is the thing
/// people here have in common. Press and hold a comment to delete your own, or
/// to report or block someone else.
class DogCommentsSection extends ConsumerStatefulWidget {
  const DogCommentsSection({super.key, required this.dogId, this.readOnly = false});

  final String dogId;

  /// An archived dog keeps its comments but takes no new ones (the rules
  /// refuse them too), so the composer is left out.
  final bool readOnly;

  @override
  ConsumerState<DogCommentsSection> createState() => _DogCommentsSectionState();
}

class _DogCommentsSectionState extends ConsumerState<DogCommentsSection>
    with AutomaticKeepAliveClientMixin {
  final _input = TextEditingController();
  bool _posting = false;

  /// The id of the comment in the box, kept while its text is: Post again
  /// after "didn't go through" is then the same comment, not a second one.
  String? _id;
  String? _error;

  /// Scrolled away, the page's list would drop this and the words in it.
  @override
  bool get wantKeepAlive => _input.text.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _input.addListener(updateKeepAlive);
  }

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
    final sent = _input.text;
    final result =
        await ref.read(commentsControllerProvider(widget.dogId)).post(
              sent,
              id: _id ??= newDogId(),
            );
    if (!mounted) return;
    setState(() => _posting = false);
    switch (result) {
      case PostResult.posted:
        _id = null;
        final left = _notPosted(_input.text, sent);
        if (left != _input.text) {
          _input.value = TextEditingValue(
            text: left,
            selection: TextSelection.collapsed(offset: left.length),
          );
        }
        if (left.isEmpty) FocusScope.of(context).unfocus();
      case PostResult.filtered:
        setState(() => _error = kFilteredCommentMessage);
      case PostResult.dailyLimit:
        setState(() => _error =
            'You’ve posted as many comments as you can today. Try again tomorrow.');
      case PostResult.closed:
        setState(() => _error = 'This dog doesn’t take new comments any more.');
      case PostResult.failed:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sorry, your comment didn’t go through. Try again.')),
        );
      case PostResult.invalid:
        break;
    }
  }

  /// What of [now], in the box, is still to be posted after [sent] was: words
  /// typed meanwhile are the next comment, and nothing goes out twice.
  static String _notPosted(String now, String sent) {
    if (now.trim() == sent.trim()) return '';
    final gone = sent.trimRight();
    // Rewritten: all of it.
    if (!now.startsWith(gone)) return now;
    final rest = now.substring(gone.length);
    if (_onlyStops.hasMatch(rest)) return '';
    // Cut only at a space. Without one it is the last word made longer
    // ("him" to "himself", "12" to "12.5"): all of it.
    return _toNextWord.hasMatch(rest) ? rest.replaceFirst(_toNextWord, '') : now;
  }

  static final _onlyStops = RegExp(r'^[\s.,;:!?।…]*$');
  static final _toNextWord = RegExp(r'^[.,;:!?।…]*\s+');

  Widget _notLoaded(String words) => NotLoaded(
        words,
        retryKey: const Key('comments-retry'),
        onRetry: () => readAgain(ref, dogCommentsProvider(widget.dogId),
            () => ref.invalidate(dogCommentsProvider(widget.dogId))),
      );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final me = ref.watch(currentUserProvider);
    final browsing = ref.watch(signedOutBrowsingProvider);
    final comments = ref.watch(visibleCommentsProvider(widget.dogId));
    final quiet =
        theme.textTheme.bodyMedium?.copyWith(color: context.snout.inkMuted);

    return ReadApart(child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpace.l),
        Heading(Text('COMMENTS',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: context.snout.inkMuted))),
        const SizedBox(height: AppSpace.s),
        comments.when(
          loading: () => const Loading(child: Column(
            children: [
              SkeletonBlock(height: 14),
              SizedBox(height: AppSpace.s),
              SkeletonBlock(height: 14, width: 200),
              SizedBox(height: AppSpace.l),
              SkeletonBlock(height: 14),
              SizedBox(height: AppSpace.s),
              SkeletonBlock(height: 14, width: 140),
            ],
          )),
          error: (_, _) => _notLoaded('Sorry, we couldn’t load comments.'),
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
                        canAct: me != null || browsing,
                      ),
                  ],
                ),
        ),
        if (comments.hasValue &&
            ref.watch(dogCommentsProvider(widget.dogId)
                .select((read) => read.hasError)))
          _notLoaded('We couldn’t load the newest comments.'),
        if (me == null && browsing && !widget.readOnly)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const Key('comment-sign-in'),
              onPressed: () => requireAccount(context, 'comment'),
              child: const Text('Add a comment'),
            ),
          ),
        if (me != null && !widget.readOnly) ...[
          const SizedBox(height: AppSpace.s),
          // A pencil line to write on and Post in a pencil edge (R9-10):
          // the field's line and the button's edge come from the theme.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: FieldName('Add a comment', hintedBy: _input, child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 4,
                  inputFormatters: const [
                    RuneLimitFormatter(kMaxCommentLength)
                  ],
                  textCapitalization: TextCapitalization.sentences,
                  // Every change: the counter shows near the limit.
                  onChanged: (_) => setState(() {
                    _error = null;
                    _id = null;
                  }),
                  decoration: InputDecoration(
                    hintText: 'Add a comment',
                    error: fieldError(_error),
                    counterText:
                        runeCounterText(_input.text, kMaxCommentLength),
                  ),
                )),
              ),
              const SizedBox(width: AppSpace.s),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: AsyncButton.outlined(
                  buttonKey: const Key('comment-post'),
                  busy: _posting,
                  ownSpinner: false, // the rules sheet may come first
                  // Narrower than the theme's: it sits beside the field.
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    minimumSize: const Size(44, 44),
                  ),
                  onPressed: _post,
                  child: const Text('Post'),
                ),
              ),
            ],
          ),
        ],
      ],
    ));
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

  String get _name => comment.authorName ?? 'A neighbor';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final quiet = text.bodyMedium?.copyWith(color: context.snout.inkMuted);
    final id = comment.authorId;
    // Display names may repeat; the username tells two Ashas apart (sb39).
    // Nothing until it loads, and nothing for someone who hasn't picked one.
    final handle = id == null || comment.isDeleted
        ? null
        : ref.watch(usernameOfProvider(id)).value;
    // A journal line: a mono stamp (date · author), then the body, hairline
    // below; the author's initial in a pencil ring beside it (R9-10).
    final actions = comment.isDeleted || !canAct
        ? null
        : () => unawaited(_showActions(context, ref));
    return Semantics(
      container: true,
      // Holding a comment down is hard to find by ear: an action of its own.
      customSemanticsActions: {
        CustomSemanticsAction(
            label: isMine ? 'Delete comment' : 'Report or block'): ?actions,
      },
      child: InkWell(
        onLongPress: actions,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 10, right: 10),
              child: CommentInitial(
                name: _name,
                seed: comment.authorId ?? _name,
              ),
            ),
            Expanded(
              child: JournalLine(
                stamp: '${commentDateLabel(comment.createdAt)} · $_name',
                handle: handle,
                child: comment.isDeleted
                    ? Text('Comment deleted.',
                        style: quiet?.copyWith(fontStyle: FontStyle.italic))
                    : Text(comment.body,
                        style: text.bodyLarge?.copyWith(height: 1.45)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showActions(BuildContext context, WidgetRef ref) async {
    if (!await requireAccount(context, 'report or block') || !context.mounted) {
      return;
    }
    final action = await showSpringSheet<_CommentAction>(
      context: context,
      builder: (sheetContext, _) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            if (isMine)
              ListTile(
                leading: Icon(PhosphorIcons.trash(),
                    color: context.snout.redPencil),
                title: const Text('Delete comment'),
                subtitle: const Text('It’ll show as deleted.'),
                onTap: () => Navigator.pop(sheetContext, _CommentAction.delete),
              )
            else ...[
              ListTile(
                leading:
                    Icon(PhosphorIcons.flag(), color: context.snout.redPencil),
                title: const Text('Report comment'),
                onTap: () => Navigator.pop(sheetContext, _CommentAction.report),
              ),
              if (comment.authorId != null)
                ListTile(
                  leading:
                      Icon(PhosphorIcons.prohibit(), color: context.snout.inkMuted),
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
        final ok = await whileBusy(
            context, () => controller.deleteOwn(comment.id),
            onTimeout: () => false);
        if (!ok && context.mounted) {
          _say(context, 'Sorry, we couldn’t delete your comment. Try again.');
        }
      case _CommentAction.block:
        final ok = await whileBusy(
            context, () => controller.block(comment.authorId!),
            onTimeout: () => false);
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

/// The author's initial in a pencil ring, seeded by the author so their ring
/// is the same on every comment. Decoration only: the stamp says the name.
class CommentInitial extends StatelessWidget {
  const CommentInitial({required this.name, required this.seed, super.key});

  final String name;
  final Object seed;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 34,
        child: PencilBorder(
          seed: 'comment-${seed.toString()}',
          shape: PencilShape.circle,
          color: t.inkMuted,
          width: 1.3,
          child: Center(
            child: Text(
              initial.toUpperCase(),
              style: Theme.of(context)
                  .textTheme
                  .labelLarge
                  ?.copyWith(color: t.ink),
            ),
          ),
        ),
      ),
    );
  }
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
