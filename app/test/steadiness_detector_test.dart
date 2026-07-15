import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/scan/application/steadiness_detector.dart';

/// The scan screen's auto-capture rule (TD-BETA-NOSE). Pure logic, so the rule
/// that decides when to freeze the camera is testable without a camera.
Uint8List _frame(int value, {int length = 2000}) =>
    Uint8List.fromList(List.filled(length, value));

/// A frame whose sampled bytes differ from [base] by [delta].
Uint8List _frameShifted(int base, int delta, {int length = 2000}) =>
    Uint8List.fromList(List.filled(length, base + delta));

void main() {
  group('SteadinessDetector', () {
    test('the first frame never settles — there is nothing to compare to', () {
      final detector = SteadinessDetector(framesToSettle: 3);
      expect(detector.addFrame(_frame(120)), 0.0);
      expect(detector.isSettled, isFalse);
    });

    test('identical frames settle after framesToSettle comparisons', () {
      final detector = SteadinessDetector(framesToSettle: 3);
      detector.addFrame(_frame(120)); // primes the buffer
      expect(detector.addFrame(_frame(120)), closeTo(1 / 3, 0.001));
      expect(detector.addFrame(_frame(120)), closeTo(2 / 3, 0.001));
      expect(detector.addFrame(_frame(120)), 1.0);
      expect(detector.isSettled, isTrue);
    });

    test('small changes count as still — sensor noise must not reset a hold',
        () {
      final detector = SteadinessDetector(threshold: 6, framesToSettle: 2);
      detector.addFrame(_frame(120));
      detector.addFrame(_frameShifted(120, 3));
      expect(detector.addFrame(_frameShifted(120, 6)), 1.0);
    });

    test('movement above the threshold resets the hold to zero', () {
      final detector = SteadinessDetector(threshold: 6, framesToSettle: 3);
      detector.addFrame(_frame(120));
      detector.addFrame(_frame(120));
      expect(detector.steadiness, greaterThan(0));

      // A big luminance swing = the dog moved. A half-steady shot is a blurry
      // one, so the hold restarts rather than limping to a capture.
      expect(detector.addFrame(_frame(20)), 0.0);
      expect(detector.isSettled, isFalse);
    });

    test('steadiness never exceeds 1.0 once settled', () {
      final detector = SteadinessDetector(framesToSettle: 2);
      for (var i = 0; i < 10; i++) {
        detector.addFrame(_frame(90));
      }
      expect(detector.steadiness, 1.0);
    });

    test('a resolution change restarts rather than comparing mismatched buffers',
        () {
      final detector = SteadinessDetector(framesToSettle: 2);
      detector.addFrame(_frame(120, length: 2000));
      detector.addFrame(_frame(120, length: 2000));
      expect(detector.steadiness, greaterThan(0));

      expect(detector.addFrame(_frame(120, length: 900)), 0.0);
    });

    test('reset() forgets history', () {
      final detector = SteadinessDetector(framesToSettle: 2);
      detector.addFrame(_frame(120));
      detector.addFrame(_frame(120));
      detector.addFrame(_frame(120));
      expect(detector.isSettled, isTrue);

      detector.reset();
      expect(detector.steadiness, 0.0);
      expect(detector.isSettled, isFalse);
      // Post-reset the next frame primes again — it must not settle instantly.
      expect(detector.addFrame(_frame(120)), 0.0);
    });
  });
}
