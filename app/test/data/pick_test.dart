import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/env/app_version.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/scan/scan_result.dart';

Dog _dog(String id, {String owner = 'alice'}) => Dog(
      id: id,
      name: id,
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
  breedTop3: const [],
  pipelineVersion: 'p7',
);

final _near = _dog('near');
final _seen = _dog('seen');

PickRound _round({String? top = 'seen', double? topScore = 0.7}) => PickRound(
      offer: PickOffer(
        area: const {
          'near': (score: null, breedAgreement: null),
          'seen': (score: 0.69, breedAgreement: 0.1),
        },
        candidates: [
          ScanCandidate(dog: _seen, score: 0.7, rank: 2, breedAgreement: 0.5),
        ],
        modelId: 'm1',
        topDogId: top,
        topScore: topScore,
        ticket: _ticket,
      ),
      options: [_near, _seen],
    );

Map<String, Object?> _create(Dog? dog,
        {PickRound? round, String uid = 'me', bool trainingOk = false}) =>
    pickCreate(
      uid: uid,
      dog: dog,
      round: round ?? _round(),
      ticket: _ticket,
      trainingOk: trainingOk,
      createdAt: 'now',
    );

void main() {
  group('the pick a person makes (ADR-0038)', () {
    test('every picked dog waits for review, the owner\'s own too', () {
      for (final uid in ['me', 'alice']) {
        final c = _create(_near, uid: uid);
        expect(c['answer'], 'yes');
        expect(c['status'], 'pending');
        expect(c['ownerUid'], 'alice');
        expect((c['crop'] as Blob).bytes, [9, 8, 7]);
      }
    });

    test('the training opt-in is stored only when on, and only with a photo',
        () {
      expect(_create(_near), isNot(contains('trainingOk')));
      expect(_create(_near, trainingOk: true)['trainingOk'], isTrue);
      expect(_create(null, trainingOk: true), isNot(contains('trainingOk')));
      // Nothing else about the pick changes with it.
      expect(_create(_near, trainingOk: true).keys.toSet().difference(
          _create(_near).keys.toSet()), {'trainingOk'});
    });

    test('a pick from an older build is not opted in', () {
      expect(parseTrainingOk({'answer': 'yes', 'status': 'approved'}), isFalse);
      expect(parseTrainingOk({'trainingOk': false}), isFalse);
      expect(parseTrainingOk({'trainingOk': 'yes'}), isFalse);
      expect(parseTrainingOk({'trainingOk': true}), isTrue);
    });

    test('the crop goes with a review unless the photo may teach', () {
      ScanConfirmation item({bool pick = true, bool opted = false}) =>
          ScanConfirmation(
            id: 'c',
            dogId: 'b',
            status: ConfirmationStatus.pending,
            isPick: pick,
            trainingOk: opted,
          );
      Map<String, Object?> write(ScanConfirmation c, bool approve) =>
          reviewUpdate(
            item: c,
            uid: 'admin',
            approve: approve,
            reviewedAt: 'now',
            deleted: 'gone',
          );
      const approved = {
        'status': 'approved',
        'reviewedBy': 'admin',
        'reviewedAt': 'now',
      };
      expect(write(item(), true), {...approved, 'crop': 'gone'});
      expect(write(item(opted: true), true), approved);
      expect(write(item(pick: false), true), {...approved, 'crop': 'gone'});
      for (final c in [item(), item(opted: true), item(pick: false)]) {
        expect(write(c, false),
            {...approved, 'status': 'rejected', 'crop': 'gone'});
      }
      expect(item().mayTeach, isFalse);
      expect(item(opted: true).mayTeach, isTrue);
      expect(item(pick: false).mayTeach, isFalse,
          reason: 'a plain yes is not a yes to teaching');
    });

    test('an area-only dog repeats its area row: no rank, no score', () {
      final scan = _create(_near)['scan']! as Map;
      expect(scan, {
        'scanId': 's1',
        'score': null,
        'rank': null,
        'breedAgreement': null,
        'breedTop3': isEmpty,
        'pipelineVersion': 'p7',
      });
    });

    test('a candidate\'s row wins over its area row', () {
      final scan = _create(_seen)['scan']! as Map;
      expect(scan['score'], 0.7);
      expect(scan['rank'], 2);
      expect(scan['breedAgreement'], 0.5);
    });

    test('a row of a dog this phone did not hold is repeated all the same', () {
      final round = PickRound(
        offer: PickOffer(
          area: const {'near': (score: 0.1, breedAgreement: null)},
          rows: const {'near': (score: 0.6, rank: 3, breedAgreement: 0.4)},
          candidates: const [],
          modelId: 'm1',
          ticket: _ticket,
        ),
        options: [_near],
      );
      final scan = _create(_near, round: round)['scan']! as Map;
      expect((scan['score'], scan['rank'], scan['breedAgreement']),
          (0.6, 3, 0.4));
    });

    test('the pick holds counts and the guess, and no id merely shown', () {
      final c = _create(_seen);
      expect(c['pick'], {
        'shownCount': 2,
        'pickedIndex': 1,
        'topShown': true,
        'topDogId': 'seen',
        'topScore': 0.7,
        'modelId': 'm1',
        'appVersion': kAppVersion,
      });
      expect(c.toString(), isNot(contains('near')));
    });

    test('no guess: null, and not shown', () {
      final pick =
          _create(_near, round: _round(top: null, topScore: null))['pick']!
              as Map;
      expect(pick['topDogId'], isNull);
      expect(pick['topScore'], isNull);
      expect(pick['topShown'], isFalse);
    });

    test('none keeps no picture, names no dog and needs no review', () {
      final c = _create(null);
      expect(c['answer'], 'none');
      expect(c['status'], 'approved');
      for (final key in ['dogId', 'ownerUid', 'crop']) {
        expect(c.containsKey(key), isFalse, reason: key);
      }
      final scan = c['scan']! as Map;
      expect(scan['score'], isNull);
      expect(scan['rank'], isNull);
      expect((c['pick']! as Map).keys.toSet(), {
        'shownCount', 'topDogId', 'topScore', 'modelId', 'appVersion', //
      });
    });
  });

  group('a pick whose answer got lost', () {
    final denied =
        FirebaseException(plugin: 'firestore', code: 'permission-denied');
    const mine = {'answer': 'yes', 'dogId': 'near'};
    var reads = 0;

    Future<void> settle({
      required Map<String, Object?> data,
      Object? error,
      Map<String, dynamic>? stored,
      bool readFails = false,
    }) {
      reads = 0;
      return settlePick(
        data: data,
        write: () async {
          if (error != null) throw error;
        },
        readStored: () async {
          reads++;
          if (readFails) throw denied;
          return stored;
        },
      );
    }

    test('a pick that goes through reads nothing', () async {
      await settle(data: mine);
      expect(reads, 0);
    });

    test('the same pick is already there: it counts as recorded', () async {
      await settle(data: mine, error: denied, stored: {...mine, 'x': 1});
      await settle(
          data: mine, error: const QuotaUsedUp(), stored: {...mine});
      expect(reads, 1);
    });

    test('another dog, or none, is there: says which', () async {
      for (final (stored, dogId) in [
        ({'answer': 'yes', 'dogId': 'seen'}, 'seen'),
        ({'answer': 'none'}, null),
      ]) {
        await expectLater(
          settle(data: mine, error: denied, stored: stored),
          throwsA(isA<AlreadyPicked>()
              .having((e) => e.dogId, 'dogId', dogId)
              .having((e) => e.trainingOk, 'trainingOk', isFalse)),
        );
      }
    });

    test('the same dog with another opt-in: says what is stored', () async {
      await expectLater(
        settle(
            data: mine, error: denied, stored: {...mine, 'trainingOk': true}),
        throwsA(isA<AlreadyPicked>()
            .having((e) => e.dogId, 'dogId', 'near')
            .having((e) => e.trainingOk, 'trainingOk', isTrue)),
      );
    });

    test('nothing there, or no reading it: the first error stands', () async {
      await expectLater(settle(data: mine, error: denied), throwsA(denied));
      await expectLater(settle(data: mine, error: denied, readFails: true),
          throwsA(denied));
      await expectLater(settle(data: mine, error: const QuotaUsedUp()),
          throwsA(isA<QuotaUsedUp>()));
    });

    test('any other error is not looked into', () async {
      await expectLater(settle(data: mine, error: StateError('offline')),
          throwsStateError);
      expect(reads, 0);
    });
  });

  group('you and Snoutbook', () {
    const same = PickRecord(dogId: 'a', topDogId: 'a');
    const other = PickRecord(dogId: 'a', topDogId: 'b');
    const none = PickRecord(topDogId: 'b');
    const noGuess = PickRecord(dogId: 'a');

    void expectTally(List<PickRecord> picks, int s, int t, int streak) {
      final tally = PickTally.of(picks);
      expect((tally.same, tally.total, tally.streak), (s, t, streak));
    }

    test('counts newest first; none and no guess never count', () {
      expectTally([], 0, 0, 0);
      expectTally([same, same, other, same], 3, 4, 2);
      expectTally([other, same], 1, 2, 0);
      expectTally([none, same, noGuess, none, same, other], 2, 3, 2);
    });

    test('a confirmation from before picks is not one', () {
      expect(PickRecord.fromMap({'dogId': 'a', 'answer': 'yes'}), isNull);
      final r = PickRecord.fromMap({
        'dogId': 'a',
        'pick': {'topDogId': 'b'},
      })!;
      expect((r.dogId, r.topDogId), ('a', 'b'));
    });
  });
}
