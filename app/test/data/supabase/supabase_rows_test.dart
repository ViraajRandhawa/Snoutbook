import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/env/backend.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/supabase/rows.dart';
import 'package:pawid/data/supabase/supabase_comments_repository.dart';
import 'package:pawid/data/supabase/supabase_confirmation_repository.dart';
import 'package:pawid/data/supabase/supabase_dog_repository.dart';
import 'package:pawid/data/supabase/supabase_map_pin_repository.dart';

/// The Supabase build maps rows onto the Firestore documents' shape so one
/// set of model mappers serves both backends (ADR-0049).
void main() {
  test('the default build is the Firebase one', () {
    expect(kSupabase, isFalse);
  });

  test('camelKeys renames the top level only', () {
    expect(camelKeys({'week_points': 3, 'scan': {'breed_top3': 1}, 'id': 'x'}), {
      'weekPoints': 3,
      'scan': {'breed_top3': 1},
      'id': 'x',
    });
  });

  test('dateOf reads a timestamptz string and nothing else', () {
    expect(dateOf('2026-12-09T10:00:00+00:00')!.toUtc(), DateTime.utc(2026, 12, 9, 10));
    expect(dateOf(null), isNull);
    expect(dateOf('soon'), isNull);
    expect(dateOf(5), isNull);
  });

  group('dogPhotoUrl', () {
    const base = 'https://p.supabase.co';
    test('maps the Firestore-era path and the bucket name to one URL', () {
      const want = '$base/storage/v1/object/public/dog-photos/d1/p1.jpg';
      expect(dogPhotoUrl('dogs/d1/photos/p1.jpg', base: base), want);
      expect(dogPhotoUrl('d1/p1.jpg', base: base), want);
    });
    test('refuses anything else', () {
      for (final p in ['scans/a/b.jpg', 'd1', '../p.jpg', 'dogs/../photos/p.jpg', 'a/b/c']) {
        expect(dogPhotoUrl(p, base: base), isNull, reason: p);
      }
    });
  });

  test('a dog row reads like a dog document', () {
    final d = SupabaseDogRepository.dog({
      'id': 'd1',
      'name': 'Kalu',
      'age_band': 'adult',
      'area_label': 'Indiranagar',
      'approx_geohash': 'tdr1v',
      'created_at': '2026-12-01T00:00:00Z',
    });
    expect(d.id, 'd1');
    expect(d.name, 'Kalu');
    expect(d.ageBand, 'adult');
    expect(d.areaLabel, 'Indiranagar');
    expect(SupabaseDogRepository.dogMap({'approx_geohash': 'tdr1v'}), {
      'approxLocation': {'geohash': 'tdr1v'},
    });
  });

  test('write fields become columns', () {
    expect(
      SupabaseDogRepository.columns({
        'areaLabel': 'x',
        'approxLocation': {'geohash': 'tdr1v'},
        'keyPhotoCrop': null,
      }),
      {'area_label': 'x', 'approx_geohash': 'tdr1v', 'key_photo_crop': null},
    );
  });

  test('a comment row, and a tombstone', () {
    final c = SupabaseCommentsRepository.comment({
      'id': 'c1',
      'body': '',
      'author_id': null,
      'author_name': 'Deleted account',
      'created_at': '2026-12-01T00:00:00Z',
      'deleted_at': '2026-12-02T00:00:00Z',
    });
    expect(c.body, '');
    expect(c.authorId, isNull);
    expect(c.deletedAt, isNotNull);
  });

  test('a pin row needs a kind, a cell, a name and a seen time', () {
    final row = {
      'dog_id': 'd1',
      'cell': 'tdr1v',
      'kind': 'street',
      'name': 'Kalu',
      'seen_at': '2026-12-01T00:00:00Z',
    };
    final pin = SupabaseMapPinRepository.pin(row)!;
    expect(pin.dogId, 'd1');
    expect(pin.kind, DogKind.street);
    expect(SupabaseMapPinRepository.pin({...row, 'seen_at': null}), isNull);
  });

  group('scan confirmations', () {
    test('bytea goes both ways and bad hex is dropped', () {
      final bytes = Uint8List.fromList([0, 15, 255]);
      expect(SupabaseConfirmationRepository.hex(bytes), r'\x000fff');
      expect(SupabaseConfirmationRepository.bytea(r'\x000fff'), bytes);
      expect(SupabaseConfirmationRepository.bytea(r'\x0g'), isNull);
      expect(SupabaseConfirmationRepository.bytea('abc'), isNull);
    });

    test('a pick row reads like a pick document', () {
      final c = SupabaseConfirmationRepository.confirmation({
        'scan_id': 's1',
        'dog_id': 'd1',
        'confirmer_uid': 'u1',
        'answer': 'yes',
        'status': 'pending',
        'crop': r'\xffd8',
        'scan': {'score': 0.9, 'breedAgreement': null},
        'pick': {'shownCount': 3},
        'training_ok': null,
        'created_at': '2026-12-01T00:00:00Z',
      });
      expect(c.id, 's1');
      expect(c.dogId, 'd1');
      expect(c.status, ConfirmationStatus.pending);
      expect(c.crop, [0xff, 0xd8]);
      expect(c.score, 0.9);
      expect(c.isPick, isTrue);
      expect(c.trainingOk, isFalse);
      expect(c.createdAt, isNotNull);
    });

    test('a pick record from a row', () {
      final r = PickRecord.fromMap(SupabaseConfirmationRepository.docOf({
        'dog_id': null,
        'pick': {'topDogId': 'd2'},
        'created_at': '2026-12-01T00:00:00Z',
      }))!;
      expect(r.dogId, isNull);
      expect(r.topDogId, 'd2');
      expect(r.at, isNotNull);
    });
  });

  group('only the columns the app reads (column grants)', () {
    test('a dog read names its columns and none of the hidden ones', () {
      final cols = SupabaseDogRepository.readColumns.split(', ');
      expect(cols, containsAll(['id', 'name', 'photo_base64', 'approx_geohash']));
      expect(cols, contains('breed_estimate'), reason: 'Dog.breed falls back to it');
      for (final hidden in ['deleted_by', 'purge_held_at', 'deleted_at', 'place_evidence']) {
        expect(cols, isNot(contains(hidden)));
      }
      // Every column is one the mapper reads.
      final row = {for (final c in cols) c: null, 'id': 'd1', 'approx_geohash': 'tdr1v'};
      final dog = SupabaseDogRepository.dog(row);
      expect(dog.id, 'd1');
      expect(dog.approxGeohash, 'tdr1v');
    });

    test("a comment read without deleted_at: the empty body is the tombstone", () {
      final c = SupabaseCommentsRepository.comment({
        'id': 'c1', 'body': '', 'author_id': null, 'author_name': 'Someone',
        'created_at': '2026-12-11T10:00:00Z',
      });
      expect(c.isDeleted, isTrue);
      final live = SupabaseCommentsRepository.comment({
        'id': 'c2', 'body': 'Hi', 'author_id': 'u1', 'author_name': 'A',
        'created_at': '2026-12-11T10:00:00Z',
      });
      expect(live.isDeleted, isFalse);
    });
  });

  group('a DELETE the filtered channel never carries (A2)', () {
    test('re-reads when the deleted key is on screen', () {
      expect(deleteHits({'id': 'c2'}, 'id', {'c1', 'c2'}), isTrue);
      expect(deleteHits({'id': 'c9'}, 'id', {'c1', 'c2'}), isFalse);
    });

    test("re-reads when it can't tell", () {
      expect(deleteHits({'id': 'c9'}, null, {'c1'}), isTrue);
      expect(deleteHits({'id': 'c9'}, 'id', null), isTrue);
      expect(deleteHits(const {}, 'id', {'c1'}), isFalse);
    });
  });
}
