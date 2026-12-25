import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/auth/application/signed_out.dart';
import 'package:pawid/data/account/account_deletion_repository.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/comments/comments_repository.dart';
import 'package:pawid/data/comments/dog_comment.dart';
import 'package:pawid/data/comments/report.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/data/users/username_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/comments/application/comment_filter.dart';
import 'package:pawid/features/comments/application/comments_controller.dart';
import 'package:pawid/features/comments/presentation/comment_rules_sheet.dart';
import 'package:pawid/features/comments/presentation/dog_comments_section.dart';
import 'package:pawid/features/comments/presentation/report_sheet.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'fakes/fake_comments_repository.dart';
import 'fakes/fake_username_repository.dart';
import 'fakes/bad_names.dart';
import 'fakes/spoken.dart';

Dog _dog({String? notes, String? areaLabel, String name = 'Bruno'}) => Dog(
      id: 'd1',
      name: name,
      status: 'active',
      sex: 'male',
      ageBand: 'adult',
      earNotch: 'yes',
      collar: 'no',
      temperamentTags: const [],
      registeredBy: 'alice',
      notes: notes,
      areaLabel: areaLabel,
    );

class _NoopUserRepository implements UserRepository {
  @override
  Future<void> ensureProfile(AppUser user) async {}

  @override
  Future<String?> displayNameOf(String uid) async => null;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

const _me = AppUser(uid: 'me', displayName: 'Priya');

DogComment _comment(
  String id, {
  String? authorId = 'alice',
  String authorName = 'Alice',
  String body = 'Saw him by the tea stall',
  bool deleted = false,
}) =>
    DogComment(
      id: id,
      body: deleted ? '' : body,
      authorId: authorId,
      authorName: authorName,
      createdAt: DateTime(2026, 11, 13),
      deletedAt: deleted ? DateTime(2026, 11, 13) : null,
    );

Future<ProviderContainer> _container(FakeCommentsRepository repo,
    {AppUser? user = _me}) async {
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider
          .overrideWithValue(FakeAuthRepository(initialUser: user)),
      userRepositoryProvider.overrideWithValue(_NoopUserRepository()),
      commentsRepositoryProvider.overrideWithValue(repo),
    ],
  );
  addTearDown(container.dispose);
  await container.read(authControllerProvider.future);
  return container;
}

/// The real app's router settles auth before any screen; watching the
/// controller here stands in for that.
Widget _app(
  FakeCommentsRepository repo,
  Widget child, {
  AppUser? user = _me,
  CommentRulesStore? rules,
  DateTime Function()? clock,
  bool browsing = false,
  FakeUsernameRepository? usernames,
}) =>
    ProviderScope(
      overrides: [
        if (usernames != null)
          usernameRepositoryProvider.overrideWithValue(usernames),
        authRepositoryProvider
            .overrideWithValue(FakeAuthRepository(initialUser: user)),
        userRepositoryProvider.overrideWithValue(_NoopUserRepository()),
        commentsRepositoryProvider.overrideWithValue(repo),
        commentRulesStoreProvider
            .overrideWithValue(rules ?? FakeCommentRulesStore()),
        if (clock != null) clockProvider.overrideWithValue(clock),
        if (browsing) signedOutBrowsingProvider.overrideWithValue(true),
      ],
      child: MaterialApp(
        home: Consumer(
          builder: (context, ref, child) {
            ref.watch(authControllerProvider);
            return child!;
          },
          child: child,
        ),
      ),
    );

Widget _section() => Scaffold(
      body: ListView(children: const [DogCommentsSection(dogId: 'd1')]),
    );

void main() {
  group('DogComment', () {
    test('reads a live comment', () {
      final when = DateTime.utc(2026, 11, 13, 10);
      final c = DogComment.fromMap('c1', {
        'body': 'Saw him by the tea stall',
        'authorId': 'alice',
        'authorName': 'Alice',
        'createdAt': Timestamp.fromDate(when),
      });
      expect(c.id, 'c1');
      expect(c.body, 'Saw him by the tea stall');
      expect(c.authorId, 'alice');
      expect(c.createdAt!.toUtc(), when);
      expect(c.isDeleted, isFalse);
    });

    test('a tombstone is deleted', () {
      final c = DogComment.fromMap('c1', {
        'body': '',
        'authorId': 'alice',
        'authorName': 'Alice',
        'deletedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 13)),
      });
      expect(c.isDeleted, isTrue);
      expect(c.body, isEmpty);
    });

    test("a departed author's blank uid reads as no author", () {
      final c = DogComment.fromMap('c1', {
        'body': '',
        'authorId': '',
        'authorName': FirestoreAccountDeletionRepository.deletedAttribution,
        'deletedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 13)),
      });
      expect(c.authorId, isNull);
    });

    test('the local echo has no createdAt yet', () {
      final c = DogComment.fromMap('c1', {'body': 'hi', 'authorId': 'a'});
      expect(c.createdAt, isNull);
    });
  });

  group('reports', () {
    test('wire values match firestore.rules and the Supabase reports check',
        () {
      // 'sexual' and 'photo' are Supabase's only (ADR-0052); Firebase files a
      // sexual report as 'other' and a photo report as one on the dog.
      expect(ReportReason.values.map((r) => r.wireValue), [
        'spam',
        'harassment',
        'hate',
        'unsafe-advice',
        'personal-info',
        'sexual',
        'other',
      ]);
      expect(ReportTarget.values.map((t) => t.wireValue),
          ['comment', 'dog', 'photo']);
    });

    test('a report expires inside the window firestore.rules accepts', () {
      final now = DateTime(2026, 11, 16);
      final expiry = reportExpireAt(now).difference(now);
      expect(expiry, greaterThan(const Duration(days: 351)));
      expect(expiry, lessThanOrEqualTo(const Duration(days: 365)));
    });

    test('a dog report snapshots the profile text', () {
      expect(
        dogReportSnapshot(_dog(areaLabel: 'Koramangala', notes: 'Loves biscuits')),
        'Bruno\nKoramangala\nLoves biscuits',
      );
      expect(dogReportSnapshot(_dog()), 'Bruno');
    });

    test('a dog report snapshot fits the rules cap', () {
      final s = dogReportSnapshot(_dog(notes: 'x' * 2000));
      expect(s.length, kMaxReportSnapshotLength);
    });
  });

  group('account deletion of comments', () {
    test('a live comment is blanked, de-attributed and stamped', () {
      expect(
        commentDeletionUpdate(alreadyDeleted: false, deletedAt: 'now'),
        {
          'body': '',
          'authorId': '',
          'authorName': 'a neighbor',
          'deletedAt': 'now',
        },
      );
    });

    test('a deleted comment keeps its original deletedAt', () {
      expect(
        commentDeletionUpdate(alreadyDeleted: true, deletedAt: 'now'),
        {'body': '', 'authorId': '', 'authorName': 'a neighbor'},
      );
    });
  });

  test('the comment cap matches firestore.rules', () {
    expect(kMaxCommentLength, 500);
  });

  group('CommentsController', () {
    test('posts trimmed text as the signed-in user', () async {
      final repo = FakeCommentsRepository();
      final c = await _container(repo);
      final result =
          await c.read(commentsControllerProvider('d1')).post('  Fed him.  ');
      expect(result, PostResult.posted);
      expect(repo.posted.single,
          (dogId: 'd1', body: 'Fed him.', authorId: 'me', authorName: 'Priya'));
    });

    test('refuses empty and over-long comments without writing', () async {
      final repo = FakeCommentsRepository();
      final c = await _container(repo);
      final ctl = c.read(commentsControllerProvider('d1'));
      expect(await ctl.post('   '), PostResult.invalid);
      expect(await ctl.post('a' * (kMaxCommentLength + 1)), PostResult.invalid);
      expect(repo.posted, isEmpty);
    });

    test('a filtered comment is never sent', () async {
      final repo = FakeCommentsRepository();
      final c = await _container(repo);
      expect(await c.read(commentsControllerProvider('d1')).post('you bitch'),
          PostResult.filtered);
      expect(repo.posted, isEmpty);
    });

    test('signed out, nothing can be posted', () async {
      final repo = FakeCommentsRepository();
      final c = await _container(repo, user: null);
      expect(await c.read(commentsControllerProvider('d1')).post('Hello'),
          PostResult.invalid);
    });

    test('a refusal is told apart from a lost connection (sb43)', () async {
      for (final (code, message, result) in [
        ('P0429', 'daily limit reached for comments', PostResult.dailyLimit),
        ('23514', 'dog is not active', PostResult.closed),
        ('23514', 'some other check', PostResult.failed),
      ]) {
        final repo = FakeCommentsRepository()
          ..fail = true
          ..failure = PostgrestException(message: message, code: code);
        final c = await _container(repo);
        expect(await c.read(commentsControllerProvider('d1')).post('Hello'), result);
      }
    });

    test('a failed write is reported as failed', () async {
      final repo = FakeCommentsRepository()..fail = true;
      final c = await _container(repo);
      final ctl = c.read(commentsControllerProvider('d1'));
      expect(await ctl.post('Hello'), PostResult.failed);
      expect(await ctl.deleteOwn('c1'), isFalse);
      expect(await ctl.report(_comment('c1'), ReportReason.spam), isFalse);
    });

    test('blocking yourself is refused', () async {
      final repo = FakeCommentsRepository();
      final c = await _container(repo);
      expect(await c.read(commentsControllerProvider('d1')).block('me'), isFalse);
      expect(repo.blocks, isEmpty);
    });

    test('reports a dog as the signed-in user', () async {
      final repo = FakeCommentsRepository();
      final c = await _container(repo);
      final ok = await c
          .read(commentsControllerProvider('d1'))
          .reportDog(_dog(), ReportReason.other);
      expect(ok, isTrue);
      expect(repo.reports.single, (
        commentId: null,
        dogId: 'd1',
        reason: ReportReason.other,
        reporterId: 'me',
      ));
    });

    test('reports one photo of a dog (ADR-0052)', () async {
      final repo = FakeCommentsRepository();
      final c = await _container(repo);
      final ok = await c
          .read(commentsControllerProvider('d1'))
          .reportDog(_dog(), ReportReason.sexual, photoId: 'p2');
      expect(ok, isTrue);
      expect(repo.reports.single.reason, ReportReason.sexual);
      expect(repo.reportedPhotos, ['p2']);
    });

    test('blocked people\'s comments are hidden', () async {
      final repo = FakeCommentsRepository(
        comments: [
          _comment('c1'),
          _comment('c2', authorId: 'bob', authorName: 'Bob'),
          _comment('c3', authorId: null, deleted: true),
        ],
        blocked: {'bob'},
      );
      final c = await _container(repo);
      c.listen(visibleCommentsProvider('d1'), (_, _) {});
      await c.read(dogCommentsProvider('d1').future);
      await c.read(blockedUserIdsProvider.future);
      final visible = c.read(visibleCommentsProvider('d1')).value!;
      expect(visible.map((x) => x.id), ['c1', 'c3']);
    });
  });

  group('DogCommentsSection', () {
    testWidgets('a visitor reads comments and is offered an account to write',
        (tester) async {
      final repo = FakeCommentsRepository();
      await tester.pumpWidget(
          _app(repo, _section(), user: null, browsing: true));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('comment-post')), findsNothing);
      await tester.tap(find.byKey(const Key('comment-sign-in')));
      await tester.pumpAndSettle();

      expect(find.text('Create an account to comment'), findsOneWidget);
    });

    testWidgets('empty state is one short line', (tester) async {
      await tester.pumpWidget(_app(FakeCommentsRepository(), _section()));
      await tester.pumpAndSettle();
      expect(find.text('No comments yet.'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('shows comments, tombstones, and hides blocked people',
        (tester) async {
      final repo = FakeCommentsRepository(
        comments: [
          _comment('c1', body: 'He likes biscuits'),
          _comment('c2', authorId: 'bob', authorName: 'Bob', body: 'Blocked'),
          _comment('c3', deleted: true),
        ],
        blocked: {'bob'},
      );
      await tester.pumpWidget(_app(repo, _section()));
      await tester.pumpAndSettle();
      expect(find.text('He likes biscuits'), findsOneWidget);
      expect(find.text('Blocked'), findsNothing);
      expect(find.text('Comment deleted.'), findsOneWidget);
    });

    testWidgets('the stamp adds @username to the name; nothing for someone '
        'who has none, or a deleted comment (sb39)', (tester) async {
      final repo = FakeCommentsRepository(comments: [
        _comment('c1', authorName: 'ਗੁਰਪ੍ਰੀਤ ਕੌਰ', body: 'One'),
        _comment('c2', authorId: 'asha2', authorName: 'Asha', body: 'Two'),
        _comment('c3', authorId: 'asha1', authorName: 'Asha', body: 'Three'),
        _comment('c4', authorId: 'asha1', authorName: 'Asha', deleted: true),
      ]);
      await tester.pumpWidget(_app(repo, _section(),
          usernames: FakeUsernameRepository(
              names: {'alice': 'gurpreet', 'asha1': 'asha_k'})));
      await tester.pumpAndSettle();
      expect(find.textContaining('· ਗੁਰਪ੍ਰੀਤ ਕੌਰ · @gurpreet'), findsOneWidget);
      // Two Ashas: one with a username, one without.
      // The stamp is upper-case; the username never is.
      expect(find.textContaining('· ASHA · @asha_k'), findsOneWidget);
      expect(find.textContaining(RegExp(r'· ASHA$')), findsNWidgets(2));
    });

    testWidgets('signed out: comments show, no box to write in',
        (tester) async {
      final repo = FakeCommentsRepository(comments: [_comment('c1')]);
      await tester.pumpWidget(_app(repo, _section(), user: null));
      await tester.pumpAndSettle();
      expect(find.text('Saw him by the tea stall'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('the comment box keeps its name once something is typed',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_app(FakeCommentsRepository(), _section()));
      await tester.pumpAndSettle();
      expect(badNames(tester), isEmpty);
      await tester.enterText(find.byType(TextField), 'Good dog');
      await tester.pumpAndSettle();
      expect(badNames(tester), isEmpty);
      expect(
          tester.semantics
              .simulatedAccessibilityTraversal()
              .map((n) => n.getSemanticsData())
              .where((d) => d.flagsCollection.isTextField)
              .single
              .label,
          'Add a comment',
          reason: 'the box says its own name and nothing around it');
      semantics.dispose();
    });

    testWidgets('the rules: a heading, then one rule at a time (sb52)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_app(FakeCommentsRepository(), _section(),
          rules: FakeCommentRulesStore()));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Fed him today');
      await tester.tap(find.byKey(const Key('comment-post')));
      await tester.pumpAndSettle();
      expect(headings(tester), ['Comment rules']);
      expect(
        spoken(tester),
        containsAllInOrder([
          'Comment rules',
          'Questions and complaints: $kCommentsContactEmail',
          'These rules are shown again every 12 months.',
        ]),
      );
      semantics.dispose();
    });

    testWidgets('first comment asks for the rules once, then posts',
        (tester) async {
      final repo = FakeCommentsRepository();
      final rules = FakeCommentRulesStore();
      await tester.pumpWidget(
          _app(repo, _section(), rules: rules));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Fed him today');
      await tester.tap(find.byKey(const Key('comment-post')));
      await tester.pumpAndSettle();
      expect(find.text('Comment rules'), findsOneWidget);
      expect(find.textContaining(kCommentsContactEmail), findsOneWidget);
      await tester.ensureVisible(find.text('I agree'));
      await tester.tap(find.text('I agree'));
      await tester.pumpAndSettle();
      expect(repo.posted.single.body, 'Fed him today');
      expect(rules.agreed.keys, ['me']);

      await tester.enterText(find.byType(TextField), 'And again');
      await tester.tap(find.byKey(const Key('comment-post')));
      await tester.pumpAndSettle();
      expect(find.text('Comment rules'), findsNothing);
      expect(repo.posted.map((p) => p.body), ['Fed him today', 'And again']);
    });

    testWidgets('why a comment was not posted is announced (sb52)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final repo = FakeCommentsRepository();
      final rules = FakeCommentRulesStore()..agreed['me'] = DateTime.now();
      await tester.pumpWidget(_app(repo, _section(), rules: rules));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'you chutiya');
      await tester.tap(find.byKey(const Key('comment-post')));
      await tester.pumpAndSettle();
      expect(announced(tester), [kFilteredCommentMessage]);
      semantics.dispose();
    });

    testWidgets('Post again after a failure is the same comment; other words '
        'are a new one (sb44)', (tester) async {
      final repo = FakeCommentsRepository()..fail = true;
      final rules = FakeCommentRulesStore()..agreed['me'] = DateTime.now();
      await tester.pumpWidget(_app(repo, _section(), rules: rules));
      await tester.pumpAndSettle();
      Future<void> post([String? words]) async {
        if (words != null) await tester.enterText(find.byType(TextField), words);
        await tester.tap(find.byKey(const Key('comment-post')));
        await tester.pumpAndSettle();
      }

      await post('Fed him');
      repo.fail = false;
      await post();
      expect(repo.ids, hasLength(2));
      expect(repo.ids[0], isNotNull);
      expect(repo.ids[1], repo.ids[0]);
      // The same words later, typed again.
      await post('Fed him');
      expect(repo.ids[2], isNot(repo.ids[0]));
      expect(repo.posted, hasLength(2));
    });

    // What was posted, what was typed while it was on its way, and what the
    // box holds once it is through: only what is still to be posted, and never
    // half a word.
    for (final (sent, typed, left) in [
      ('Fed him', 'Fed him. He limps', 'He limps'),
      ('Fed him', 'Fed him\nHe limps', 'He limps'),
      ('Fed him', 'Fed him ', ''),
      ('Fed him', 'Fed him.', ''),
      ('Fed him', 'Fed him :)', ':)'),
      ('Fed him', 'Fed himself', 'Fed himself'),
      ('Fed him', 'He limps', 'He limps'),
      ('Fed the dog', 'Fed the dog’s pups', 'Fed the dog’s pups'),
      ('He weighs 12', 'He weighs 12.5 kg', 'He weighs 12.5 kg'),
    ]) {
      testWidgets('"$typed" typed while "$sent" is being posted leaves '
          '"$left" in the box (sb49)', (tester) async {
        final hold = Completer<void>();
        final repo = FakeCommentsRepository()..hold = hold;
        final rules = FakeCommentRulesStore()..agreed['me'] = DateTime.now();
        await tester.pumpWidget(_app(repo, _section(), rules: rules));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), sent);
        await tester.tap(find.byKey(const Key('comment-post')));
        await tester.pump();
        await tester.pump();
        expect(repo.ids, hasLength(1), reason: 'on its way');

        await tester.enterText(find.byType(TextField), typed);
        hold.complete();
        await tester.pumpAndSettle();
        expect(repo.posted.single.body, sent);
        final box = tester.widget<TextField>(find.byType(TextField)).controller!;
        expect(box.text, left);
        // The keyboard closes only when there is nothing left to post.
        expect(tester.testTextInput.isVisible, left.isNotEmpty);
      });
    }

    // IT Rules 3(1)(c): remind people of the rules at least once a year.
    testWidgets('the rules come back a year after agreeing', (tester) async {
      final now = DateTime(2027, 11, 20);
      final repo = FakeCommentsRepository();
      final rules = FakeCommentRulesStore()
        ..agreed['me'] = now.subtract(const Duration(days: 366));
      await tester.pumpWidget(
          _app(repo, _section(), rules: rules, clock: () => now));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Still here');
      await tester.tap(find.byKey(const Key('comment-post')));
      await tester.pumpAndSettle();
      expect(find.text('Comment rules'), findsOneWidget);
      expect(find.text('These rules are shown again every 12 months.'), findsOneWidget);
      await tester.ensureVisible(find.text('I agree'));
      await tester.tap(find.text('I agree'));
      await tester.pumpAndSettle();
      expect(repo.posted.single.body, 'Still here');
      expect(rules.agreed['me'], now);
    });

    testWidgets('an agreement under a year old is not asked again',
        (tester) async {
      final now = DateTime(2027, 11, 20);
      final repo = FakeCommentsRepository();
      final rules = FakeCommentRulesStore()
        ..agreed['me'] = now.subtract(const Duration(days: 364));
      await tester.pumpWidget(
          _app(repo, _section(), rules: rules, clock: () => now));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Fed him');
      await tester.tap(find.byKey(const Key('comment-post')));
      await tester.pumpAndSettle();
      expect(find.text('Comment rules'), findsNothing);
      expect(repo.posted.single.body, 'Fed him');
    });

    testWidgets('declining the rules posts nothing', (tester) async {
      final repo = FakeCommentsRepository();
      await tester.pumpWidget(_app(repo, _section()));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.tap(find.byKey(const Key('comment-post')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Not now'));
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(repo.posted, isEmpty);
    });

    testWidgets('a filtered comment shows a plain message and is not sent',
        (tester) async {
      final repo = FakeCommentsRepository();
      final rules = FakeCommentRulesStore()..agreed['me'] = DateTime.now();
      await tester.pumpWidget(
          _app(repo, _section(), rules: rules));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'you chutiya');
      await tester.tap(find.byKey(const Key('comment-post')));
      await tester.pumpAndSettle();
      expect(find.text(kFilteredCommentMessage), findsOneWidget);
      expect(repo.posted, isEmpty);
    });

    testWidgets('long-press someone else\'s comment to report it',
        (tester) async {
      final repo = FakeCommentsRepository(comments: [_comment('c1')]);
      await tester.pumpWidget(_app(repo, _section()));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Saw him by the tea stall'));
      await tester.pumpAndSettle();
      expect(find.text('Delete comment'), findsNothing);
      expect(find.text('Block Alice'), findsOneWidget);
      await tester.tap(find.text('Report comment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ReportReason.harassment.label));
      await tester.pumpAndSettle();
      expect(repo.reports.single.commentId, 'c1');
      expect(repo.reports.single.reason, ReportReason.harassment);
      expect(find.text('Thanks for letting us know. We’ll review it.'), findsOneWidget);
    });

    testWidgets('report and delete are actions a screen reader offers (sb47)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_app(
          FakeCommentsRepository(comments: [
            _comment('c1', authorId: 'bob', authorName: 'Bob'),
            _comment('c2', authorId: _me.uid, authorName: 'Me'),
          ]),
          _section()));
      await tester.pumpAndSettle();
      tester.semantics.customAction(
          find.semantics.byAction(SemanticsAction.customAction).first,
          const CustomSemanticsAction(label: 'Report or block'));
      await tester.pumpAndSettle();
      expect(find.text('Report comment'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      tester.semantics.customAction(
          find.semantics.byAction(SemanticsAction.customAction).last,
          const CustomSemanticsAction(label: 'Delete comment'));
      await tester.pumpAndSettle();
      expect(find.text('It’ll show as deleted.'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('long-press someone else\'s comment to block them',
        (tester) async {
      final repo = FakeCommentsRepository(comments: [_comment('c1')]);
      await tester.pumpWidget(_app(repo, _section()));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Saw him by the tea stall'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Block Alice'));
      await tester.pumpAndSettle();
      expect(repo.blocks, ['alice']);
    });

    testWidgets('long-press your own comment to delete it', (tester) async {
      final repo = FakeCommentsRepository(
          comments: [_comment('c1', authorId: 'me', authorName: 'Priya')]);
      await tester.pumpWidget(_app(repo, _section()));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Saw him by the tea stall'));
      await tester.pumpAndSettle();
      expect(find.text('Report comment'), findsNothing);
      await tester.tap(find.text('Delete comment'));
      await tester.pumpAndSettle();
      expect(repo.deleted, ['c1']);
    });

    testWidgets('a failed report says so instead of thanking', (tester) async {
      final repo = FakeCommentsRepository(comments: [_comment('c1')])
        ..fail = true;
      await tester.pumpWidget(_app(repo, _section()));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Saw him by the tea stall'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Report comment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ReportReason.spam.label));
      await tester.pumpAndSettle();
      expect(find.text('Sorry, your report didn’t go through. Try again.'), findsOneWidget);
    });
  });

  group('ReportDogMenu', () {
    Widget bar(Dog dog) => Scaffold(
          appBar: AppBar(actions: [ReportDogMenu(dog: dog)]),
        );

    testWidgets('a visitor can report the dog', (tester) async {
      final repo = FakeCommentsRepository();
      await tester.pumpWidget(_app(repo, bar(_dog())));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Report this dog'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ReportReason.unsafeAdvice.label));
      await tester.pumpAndSettle();
      expect(repo.reports.single.dogId, 'd1');
      expect(repo.reports.single.commentId, isNull);
      expect(repo.reports.single.reason, ReportReason.unsafeAdvice);
    });

    testWidgets('the person who registered the dog sees no report menu',
        (tester) async {
      await tester.pumpWidget(_app(FakeCommentsRepository(), bar(_dog()), user: const AppUser(uid: 'alice', displayName: 'Alice')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('More'), findsNothing);
    });
  });

  test('comment dates are short', () {
    final now = DateTime(2026, 11, 13);
    expect(commentDateLabel(null), 'Just now');
    expect(commentDateLabel(DateTime(2026, 3, 2), now: now), '2 Mar');
    expect(commentDateLabel(DateTime(2025, 12, 31), now: now), '31 Dec 2025');
  });
}
