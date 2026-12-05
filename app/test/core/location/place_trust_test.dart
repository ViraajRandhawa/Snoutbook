import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/location/place_trust.dart';

// Lajpat Nagar, Delhi; Havelock Island, Andaman (Tim's two places).
const delhi = (lat: 28.5677, lon: 77.2433);
const havelock = (lat: 11.9761, lon: 92.9876);

/// [p] moved [metres] north.
PlacePoint north(PlacePoint p, double metres) =>
    (lat: p.lat + metres / 111195, lon: p.lon);

final now = DateTime.utc(2026, 12, 5, 10);

PhotoClue camera([DateTime? at]) =>
    PhotoClue(fromCamera: true, takenAt: at ?? now);
PhotoClue gallery([PlacePoint? gps]) =>
    PhotoClue(fromCamera: false, takenAt: now, gps: gps);
PhoneClue phone(PlacePoint p, {double accuracy = 20, DateTime? at}) =>
    PhoneClue(point: p, accuracyMetres: accuracy, at: at ?? now);

void main() {
  group('the six sources', () {
    test('confidence: high for here/photo/pinned, medium typed, low the rest',
        () {
      expect({for (final s in PlaceSource.values) s: s.confidence}, {
        PlaceSource.here: PlaceConfidence.high,
        PlaceSource.photo: PlaceConfidence.high,
        PlaceSource.pinned: PlaceConfidence.high,
        PlaceSource.typed: PlaceConfidence.medium,
        PlaceSource.upload: PlaceConfidence.low,
        PlaceSource.conflict: PlaceConfidence.low,
      });
    });

    test('chips and tones (spec §3.5)', () {
      expect([for (final s in PlaceSource.values) s.chip],
          ['HERE NOW', 'FROM PHOTO', 'PINNED', 'TYPED', 'CHECK', 'CHECK']);
      expect([for (final s in PlaceSource.values) s.tone], [
        TrustTone.sure,
        TrustTone.sure,
        TrustTone.fair,
        TrustTone.fair,
        TrustTone.check,
        TrustTone.check,
      ]);
    });

    test('parse round-trips the stored names and refuses others', () {
      for (final s in PlaceSource.values) {
        expect(PlaceSource.parse(s.name), s);
      }
      expect(PlaceSource.parse('gps'), isNull);
      expect(PlaceSource.parse(null), isNull);
      expect(PlaceConfidence.parse('medium'), PlaceConfidence.medium);
    });

    test('every source writes a homeSource the rules accept', () {
      for (final s in PlaceSource.values) {
        expect(['area', 'pin', 'here', 'checked'], contains(s.legacyHomeSource));
      }
    });

    test('older dogs: homeSource maps to the nearest source', () {
      expect(PlaceSource.ofLegacy('here', hasPlace: true), PlaceSource.here);
      expect(PlaceSource.ofLegacy('pin', hasPlace: true), PlaceSource.pinned);
      expect(
          PlaceSource.ofLegacy('checked', hasPlace: true), PlaceSource.pinned);
      expect(PlaceSource.ofLegacy('area', hasPlace: true), PlaceSource.typed);
      expect(PlaceSource.ofLegacy(null, hasPlace: true), PlaceSource.upload,
          reason: 'before round 3 a place was wherever the phone was');
      expect(PlaceSource.ofLegacy(null, hasPlace: false), isNull);
    });
  });

  group('judgePlace', () {
    test('nothing known: no place', () {
      final j = judgePlace(photos: [gallery(), gallery()]);
      expect(j.place, isNull);
      expect(j.source, isNull);
      expect(j.isConflict, isFalse);
    });

    test('here: camera shot and a sharp fix within 2 minutes', () {
      final j = judgePlace(
          photos: [camera(), camera()],
          phone: phone(delhi,
              accuracy: 100, at: now.subtract(const Duration(minutes: 2))));
      expect(j.source, PlaceSource.here);
      expect(j.place!.point, delhi);
    });

    test('a fix over 100 m is not here: upload', () {
      final j = judgePlace(
          photos: [camera(), camera()], phone: phone(delhi, accuracy: 101));
      expect(j.source, PlaceSource.upload);
    });

    test('a fix more than 2 minutes from every shot is not here: upload', () {
      final j = judgePlace(
          photos: [camera(now.subtract(const Duration(minutes: 3)))],
          phone: phone(delhi));
      expect(j.source, PlaceSource.upload);
    });

    test('gallery photos without GPS and the phone: upload', () {
      final j = judgePlace(photos: [gallery(), gallery()], phone: phone(delhi));
      expect(j.source, PlaceSource.upload);
      expect(j.source!.chip, 'CHECK');
    });

    test('photo: GPS photos within 1 km, their middle', () {
      final a = havelock, b = north(havelock, 900);
      final j = judgePlace(photos: [gallery(a), gallery(b)]);
      expect(j.source, PlaceSource.photo);
      expect(j.place!.point.lat, closeTo((a.lat + b.lat) / 2, 1e-9));
    });

    test('GPS photos more than 1 km apart: asks about the farthest', () {
      final far = north(havelock, 1200);
      final j = judgePlace(photos: [
        gallery(havelock),
        gallery(north(havelock, 300)),
        gallery(far),
      ]);
      expect(j.isConflict, isTrue);
      expect(j.source, PlaceSource.conflict);
      expect(j.place!.point, havelock, reason: 'the key photo is kept');
      expect(j.question!.point, far);
    });

    test('photo GPS and the phone within 5 km agree: photo', () {
      final j = judgePlace(
          photos: [gallery(delhi), gallery(delhi)],
          phone: phone(north(delhi, 4900), accuracy: 400));
      expect(j.source, PlaceSource.photo);
      expect(j.isConflict, isFalse);
    });

    test('Tim: photo in Havelock, phone in Delhi -> conflict, asks Havelock',
        () {
      final j = judgePlace(
          photos: [gallery(havelock), gallery(havelock)],
          phone: phone(delhi, accuracy: 300));
      expect(j.source, PlaceSource.conflict);
      expect(j.source!.confidence, PlaceConfidence.low);
      expect(j.place, const PlaceCandidate(delhi, PlaceSource.upload));
      expect(j.question, const PlaceCandidate(havelock, PlaceSource.photo));
    });

    test('just over 5 km is a conflict, just under is not', () {
      PlaceJudgement at(double m) => judgePlace(
          photos: [camera(), gallery(north(delhi, m))], phone: phone(delhi));
      expect(at(5100).isConflict, isTrue);
      expect(at(4900).isConflict, isFalse);
      expect(at(4900).source, PlaceSource.here,
          reason: 'here now is sharper than a photo that agrees');
    });
  });

  group('judgeTyped', () {
    test('typed alone: typed', () {
      final j = judgeTyped(delhi, photos: [camera(), gallery()]);
      expect(j.source, PlaceSource.typed);
      expect(j.source!.confidence, PlaceConfidence.medium);
    });

    test('typed far from the photos: conflict, keeps the typed place', () {
      final j = judgeTyped(delhi, photos: [gallery(havelock)]);
      expect(j.source, PlaceSource.conflict);
      expect(j.place!.source, PlaceSource.typed);
      expect(j.question!.point, havelock);
    });

    test('typed near the photos: typed', () {
      final j = judgeTyped(north(havelock, 3000), photos: [gallery(havelock)]);
      expect(j.source, PlaceSource.typed);
    });
  });

  group('answers and evidence', () {
    test('picking the phone place vouches for it: pinned', () {
      expect(answeredSource(const PlaceCandidate(delhi, PlaceSource.upload)),
          PlaceSource.pinned);
      expect(answeredSource(const PlaceCandidate(havelock, PlaceSource.photo)),
          PlaceSource.photo);
      expect(answeredSource(const PlaceCandidate(delhi, PlaceSource.typed)),
          PlaceSource.typed);
    });

    test('evidence keeps only a 5 km cell and a source', () {
      final e = PlaceEvidence.of(
          const PlaceCandidate(havelock, PlaceSource.photo));
      expect(e.geohash, hasLength(kGeohashPrecision));
      expect(e.geohash, encodeGeohash(havelock.lat, havelock.lon));
      expect(e.toMap(), {'source': 'photo', 'geohash': e.geohash});
      expect(PlaceEvidence.fromMap(e.toMap()), e);
    });

    test('evidence read from a doc refuses anything finer or unknown', () {
      expect(PlaceEvidence.fromMap({'source': 'photo', 'geohash': 'tunkxq'}),
          isNull);
      expect(
          PlaceEvidence.fromMap({'source': 'gps', 'geohash': 'tunkx'}), isNull);
      expect(PlaceEvidence.fromMap(null), isNull);
    });

    test('no position in any toString', () {
      final j = judgePlace(
          photos: [gallery(havelock)], phone: phone(delhi, accuracy: 300));
      for (final s in [j.toString(), j.place.toString(), j.question.toString()]) {
        expect(s, isNot(contains('28.')));
        expect(s, isNot(contains('11.')));
      }
    });
  });

  test('placeMetres: Delhi to Havelock is about 2,460 km', () {
    expect(placeMetres(delhi, havelock), closeTo(2.464e6, 0.01e6));
    expect(placeMetres(delhi, north(delhi, 1000)), closeTo(1000, 1));
  });
}
