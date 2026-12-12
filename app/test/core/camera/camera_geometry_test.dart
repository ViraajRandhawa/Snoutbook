import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/camera/camera_session.dart';
import 'package:pawid/core/camera/camera_shot.dart';
import 'package:pawid/core/camera/dog_library.dart';

void main() {
  group('previewPoint (tap to focus through the cover crop)', () {
    // A 3:4 portrait preview in a taller 390x844 phone box: cover scales it
    // to 633x844, cropping 121.5 pt off each side.
    const box = Size(390, 844);
    const preview = Size(720, 960);

    test('the centre is the centre', () {
      final p = previewPoint(box: box, preview: preview, tap: const Offset(195, 422));
      expect(p.dx, closeTo(0.5, 1e-9));
      expect(p.dy, closeTo(0.5, 1e-9));
    });

    test('the box edge is inside the preview, past the crop', () {
      final p = previewPoint(box: box, preview: preview, tap: const Offset(0, 0));
      expect(p.dx, closeTo(121.5 / 633, 1e-3));
      expect(p.dy, 0);
      final q = previewPoint(box: box, preview: preview, tap: const Offset(390, 844));
      expect(q.dx, closeTo(1 - 121.5 / 633, 1e-3));
      expect(q.dy, 1);
    });

    test('a wide box crops top and bottom instead', () {
      final p = previewPoint(
        box: const Size(400, 200),
        preview: const Size(400, 400),
        tap: const Offset(200, 0),
      );
      expect(p.dx, closeTo(0.5, 1e-9));
      expect(p.dy, closeTo(0.25, 1e-9));
    });

    test('taps outside the box are clamped, empty sizes give the centre', () {
      final p = previewPoint(box: box, preview: preview, tap: const Offset(-50, 2000));
      expect(p.dx, inInclusiveRange(0, 1));
      expect(p.dy, 1);
      expect(previewPoint(box: Size.zero, preview: preview, tap: Offset.zero), const Offset(0.5, 0.5));
      expect(previewPoint(box: box, preview: Size.zero, tap: Offset.zero), const Offset(0.5, 0.5));
    });
  });

  group('makeKey', () {
    CameraShot shot(int n) => CameraShot(bytes: Uint8List.fromList([n]), source: ShotSource.camera);
    final a = shot(1), b = shot(2), c = shot(3);

    test('moves the chosen photo to the front, the rest keep their order', () {
      expect(makeKey([a, b, c], 2), [c, a, b]);
      expect(makeKey([a, b, c], 1), [b, a, c]);
    });

    test('the key photo or an index out of range changes nothing', () {
      expect(makeKey([a, b, c], 0), [a, b, c]);
      expect(makeKey([a, b, c], 3), [a, b, c]);
      expect(makeKey([a, b, c], -1), [a, b, c]);
    });

    test('returns a new list', () {
      final shots = [a, b];
      expect(identical(makeKey(shots, 0), shots), isFalse);
    });
  });

  group('libraryPlace', () {
    test('reads lat, lng and accuracy', () {
      final p = libraryPlace({'lat': 28.61, 'lng': 77.2, 'accuracy': 12});
      expect(p, isNotNull);
      expect(p!.lat, 28.61);
      expect(p.lon, 77.2);
      expect(p.accuracyMetres, 12);
    });

    test('missing or invalid accuracy is unknown, never exact', () {
      for (final raw in [
        {'lat': 1.5, 'lng': 2.5},
        {'lat': 1.5, 'lng': 2.5, 'accuracy': -1},
        {'lat': 1.5, 'lng': 2.5, 'accuracy': double.nan},
      ]) {
        final p = libraryPlace(raw)!;
        expect(p.accuracyMetres, double.infinity);
        expect(p.isExact, isFalse);
      }
    });

    test('missing, null island and impossible places are no place', () {
      expect(libraryPlace(const {}), isNull);
      expect(libraryPlace({'lat': 28.6}), isNull);
      expect(libraryPlace({'lat': 0, 'lng': 0}), isNull);
      expect(libraryPlace({'lat': 91, 'lng': 10}), isNull);
      expect(libraryPlace({'lat': 10, 'lng': -181}), isNull);
      expect(libraryPlace({'lat': double.nan, 'lng': 10}), isNull);
      expect(libraryPlace({'lat': '28.6', 'lng': '77.2'}), isNull);
    });
  });
}
