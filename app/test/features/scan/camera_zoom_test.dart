import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/scan/presentation/camera_zoom.dart';

void main() {
  test('starts at the lens minimum', () {
    final zoom = CameraZoom(min: 1, max: 10);
    expect(zoom.level, 1);
    expect(zoom.label, '1×');
  });

  test('the pinch stops at 8× even when the lens reports more', () {
    final zoom = CameraZoom(min: 1, max: 100);
    expect(zoom.max, 8);
    zoom.startPinch();
    expect(zoom.pinch(20), isTrue);
    expect(zoom.level, 8);
  });

  test('a pinch scales from where it started, not from the last frame', () {
    final zoom = CameraZoom(min: 1, max: 8);
    zoom.startPinch();
    zoom.pinch(1.5);
    zoom.pinch(2);
    expect(zoom.level, 2);
    zoom.startPinch();
    zoom.pinch(1.5);
    expect(zoom.level, 3);
  });

  test('never goes below the minimum', () {
    final zoom = CameraZoom(min: 1, max: 8);
    zoom.startPinch();
    expect(zoom.pinch(0.3), isFalse); // already at the minimum: nothing to send
    expect(zoom.level, 1);
  });

  test('tiny moves are not sent to the camera', () {
    final zoom = CameraZoom(min: 1, max: 8);
    zoom.startPinch();
    expect(zoom.pinch(1.005), isFalse);
    expect(zoom.pinch(1.2), isTrue);
  });

  test('presets are relative to the lens minimum and only the reachable ones', () {
    expect(CameraZoom(min: 1, max: 8).presets, [1, 2]);
    expect(CameraZoom(min: 0.5, max: 4).presets, [0.5, 1]);
    expect(CameraZoom(min: 1, max: 1.5).presets, [1]);
  });

  test('a fixed lens has nothing to zoom', () {
    expect(CameraZoom(min: 1, max: 1).canZoom, isFalse);
    expect(CameraZoom(min: 1, max: 2).canZoom, isTrue);
  });

  test('select jumps to a preset and lights it', () {
    final zoom = CameraZoom(min: 1, max: 8);
    expect(zoom.select(2), isTrue);
    expect(zoom.isAt(2), isTrue);
    expect(zoom.isAt(1), isFalse);
    expect(zoom.label, '2×');
  });

  test('label shows one decimal between whole steps', () {
    final zoom = CameraZoom(min: 1, max: 8);
    zoom.startPinch();
    zoom.pinch(1.42);
    expect(zoom.label, '1.4×');
    zoom.pinch(2.98);
    expect(zoom.label, '3×');
  });
}
