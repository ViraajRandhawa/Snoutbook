import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/account/account_deletion_repository.dart';
import 'package:pawid/data/comments/dog_comment.dart';
import 'package:pawid/data/comments/report.dart';
import 'package:pawid/data/dogs/dog.dart';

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
    test('wire values match the enum in firestore.rules', () {
      expect(ReportReason.values.map((r) => r.wireValue), [
        'spam',
        'harassment',
        'hate',
        'unsafe-advice',
        'personal-info',
        'other',
      ]);
      expect(ReportTarget.values.map((t) => t.wireValue), ['comment', 'dog']);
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
}
