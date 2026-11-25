import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/scan/scan_result.dart';

Dog _dog(String owner) => Dog(
      id: 'd1',
      name: 'Fofo',
      status: 'active',
      sex: 'male',
      ageBand: 'adult',
      earNotch: 'yes',
      collar: 'unsure',
      temperamentTags: const [],
      registeredBy: owner,
    );

final _ticket = ConfirmationTicket(
  scanId: 's1',
  crop: Uint8List.fromList([9, 8, 7]),
  breedTop3: const [
    {'label': 'indie', 'confidence': 0.8},
  ],
  pipelineVersion: 'p7',
);

Map<String, Object?> _create(String owner, {required bool yes}) =>
    confirmationCreate(
      uid: 'me',
      dog: _dog(owner),
      yes: yes,
      ticket: _ticket,
      rank: 0,
      score: 0.71,
      breedAgreement: null,
      createdAt: 'now',
    );

void main() {
  group('the create (ADR-0036 §3)', () {
    test('an owner\'s yes is approved at once, with the crop', () {
      final c = _create('me', yes: true);
      expect(c['status'], 'approved');
      expect(c['answer'], 'yes');
      expect((c['crop'] as Blob).bytes, [9, 8, 7]);
      expect(c['ownerUid'], 'me');
    });

    test('anyone else\'s yes waits for the reviewer', () {
      final c = _create('alice', yes: true);
      expect(c['status'], 'pending');
      expect(c['ownerUid'], 'alice');
      expect(c['confirmerUid'], 'me');
    });

    test('a no is approved and keeps no picture', () {
      final c = _create('alice', yes: false);
      expect(c['status'], 'approved');
      expect(c['answer'], 'no');
      expect(c.containsKey('crop'), isFalse);
    });

    test('scan repeats the receipt exactly', () {
      expect(_create('alice', yes: true)['scan'], {
        'scanId': 's1',
        'score': 0.71,
        'rank': 0,
        'breedAgreement': null,
        'breedTop3': [
          {'label': 'indie', 'confidence': 0.8},
        ],
        'pipelineVersion': 'p7',
      });
    });
  });

  group('the day\'s quota', () {
    final today = utcDay(DateTime.utc(2026, 11, 25, 23, 59));

    test('a UTC day, not a local one', () {
      expect(utcDay(DateTime.utc(2026, 11, 26)), today + 1);
    });

    test('starts at 1 on a new day and counts up', () {
      expect(quotaUpdate(old: null, today: today, scanId: 'a'),
          {'day': today, 'count': 1, 'last': 'a'});
      expect(
        quotaUpdate(
            old: {'day': today - 1, 'count': 20}, today: today, scanId: 'b'),
        {'day': today, 'count': 1, 'last': 'b'},
      );
      expect(
        quotaUpdate(old: {'day': today, 'count': 4}, today: today, scanId: 'c')
            ['count'],
        5,
      );
    });

    test('a 21st is refused before it is written', () {
      expect(
        () => quotaUpdate(
          old: {'day': today, 'count': kPendingPerDay},
          today: today,
          scanId: 'x',
        ),
        throwsA(isA<QuotaUsedUp>()),
      );
    });
  });

  test('breed agreement wording', () {
    expect(BreedAgreement.of(null).label, 'Breed unknown');
    expect(BreedAgreement.of(0.25).label, 'Same breed');
    expect(BreedAgreement.of(0.24).label, 'Breeds differ');
  });

  test('the reviewer setting defaults to admin', () {
    expect(ReviewerSetting.parse(null), ReviewerSetting.admin);
    expect(ReviewerSetting.parse('weird'), ReviewerSetting.admin);
    expect(ReviewerSetting.parse('both').ownerReviews, isTrue);
    expect(ReviewerSetting.parse('owner').ownerReviews, isTrue);
  });
}
