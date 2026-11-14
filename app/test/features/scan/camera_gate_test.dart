import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/scan/presentation/camera_gate.dart';

void main() {
  test('the camera waits until the Scan tab shows', () {
    final gate = CameraGate();
    expect(gate.wanted, isFalse);
    gate.tabActive = true;
    expect(gate.wanted, isTrue);
  });

  test('switching away from the Scan tab stops the camera', () {
    final gate = CameraGate()..tabActive = true;
    gate.tabActive = false;
    expect(gate.wanted, isFalse);
  });

  test('a page pushed over the shell pauses it, and popping resumes it', () {
    final gate = CameraGate()..tabActive = true;
    gate.coveredByRoute = true;
    expect(gate.wanted, isFalse, reason: 'dog profile from a scan covers it');
    gate.coveredByRoute = false;
    expect(gate.wanted, isTrue, reason: 'back on the scanner');
  });

  test('backgrounding the app pauses it, and foregrounding resumes it', () {
    final gate = CameraGate()..tabActive = true;
    gate.appResumed = false;
    expect(gate.wanted, isFalse);
    gate.appResumed = true;
    expect(gate.wanted, isTrue);
  });

  test('a push that is still covered after a background pass stays paused', () {
    final gate = CameraGate()
      ..tabActive = true
      ..coveredByRoute = true
      ..appResumed = false;
    gate.appResumed = true;
    expect(gate.wanted, isFalse);
  });

  test('quick push and pop leaves the camera wanted only once uncovered', () {
    final gate = CameraGate()..tabActive = true;
    for (var i = 0; i < 3; i++) {
      gate.coveredByRoute = true;
      expect(gate.wanted, isFalse);
      gate.coveredByRoute = false;
      expect(gate.wanted, isTrue);
    }
  });
}
