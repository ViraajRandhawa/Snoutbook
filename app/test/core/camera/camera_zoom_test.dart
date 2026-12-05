import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/camera/camera_zoom.dart';

void main() {
  CameraZoom iphone() => CameraZoom(
        wide: (min: 1, max: 123),
        ultraWide: (min: 1, max: 123),
      );
  CameraZoom single() => CameraZoom(wide: (min: 1, max: 16));

  group('range', () {
    test('starts at 1x on the main lens', () {
      final z = iphone();
      expect(z.level, 1);
      expect(z.lens, ZoomLens.wide);
      expect(z.factor, 1);
      expect(z.label, '1×');
    });

    test('the pinch stops at 10x even when the lens reports more', () {
      final z = single();
      expect(z.max, 10);
      z.startPinch();
      expect(z.pinch(50), isTrue);
      expect(z.level, 10);
      expect(z.factor, 10);
    });

    test('with an ultra-wide the range starts at .5', () {
      expect(iphone().min, 0.5);
      expect(single().min, 1);
    });

    test('a lens that reports below 1 (Android) starts at 1 and can go down', () {
      final z = CameraZoom(wide: (min: 0.6, max: 8));
      expect(z.level, 1);
      expect(z.presets, [0.6, 1, 2, 3]);
      z.select(0.6);
      expect(z.factor, 0.6);
      expect(z.lens, ZoomLens.wide);
    });

    test('a fixed lens has nothing to zoom', () {
      expect(CameraZoom(wide: (min: 1, max: 1)).canZoom, isFalse);
      expect(single().canZoom, isTrue);
    });
  });

  group('pinch', () {
    test('scales from where it started, not from the last frame', () {
      final z = single();
      z.startPinch();
      z.pinch(1.5);
      z.pinch(2);
      expect(z.level, 2);
      z.startPinch();
      z.pinch(1.5);
      expect(z.level, 3);
    });

    test('tiny moves are not sent to the camera', () {
      final z = single();
      z.startPinch();
      expect(z.pinch(1.005), isFalse);
      expect(z.pinch(1.2), isTrue);
    });

    test('never goes below the minimum', () {
      final z = single();
      z.startPinch();
      expect(z.pinch(0.3), isFalse);
      expect(z.level, 1);
    });

    test('pinching below 1x switches to the ultra-wide, continuously', () {
      final z = iphone();
      z.startPinch();
      z.pinch(0.8);
      expect(z.lens, ZoomLens.ultraWide);
      expect(z.level, closeTo(0.8, 1e-9));
      expect(z.factor, closeTo(1.6, 1e-9), reason: '0.8x of the main lens = 1.6x of the ultra-wide');
      z.pinch(0.2);
      expect(z.level, 0.5);
      expect(z.factor, 1);
      z.pinch(1.5);
      expect(z.lens, ZoomLens.wide);
      expect(z.factor, 1.5);
    });

    test('resting near 1x does not flip lenses back and forth', () {
      final z = iphone();
      z.startPinch();
      z.pinch(0.98);
      expect(z.lens, ZoomLens.wide, reason: 'not below 0.97 yet');
      expect(z.factor, 1, reason: 'the main lens cannot go below 1');
      z.pinch(0.96);
      expect(z.lens, ZoomLens.ultraWide);
      z.pinch(0.99);
      expect(z.lens, ZoomLens.ultraWide, reason: 'back up only at 1.0');
      z.pinch(1.0);
      expect(z.lens, ZoomLens.wide);
    });
  });

  group('presets and labels', () {
    test('pills: .5 only with an ultra-wide, then 1x 2 3 when reachable', () {
      expect(iphone().presets, [0.5, 1, 2, 3]);
      expect(single().presets, [1, 2, 3]);
      expect(CameraZoom(wide: (min: 1, max: 2.5)).presets, [1, 2]);
    });

    test('select jumps to a preset and lights it', () {
      final z = iphone();
      expect(z.select(2), isTrue);
      expect(z.isLit(2), isTrue);
      expect(z.isLit(1), isFalse);
      expect(z.label, '2×');
      expect(z.select(0.5), isTrue);
      expect(z.lens, ZoomLens.ultraWide);
      expect(z.label, '.5×');
      expect(z.isLit(0.5), isTrue);
    });

    test('between presets the lower pill stays lit and shows the live value', () {
      final z = single();
      z.startPinch();
      z.pinch(1.7);
      expect(z.isLit(1), isTrue);
      expect(z.label, '1.7×');
      z.pinch(2.4);
      expect(z.isLit(2), isTrue);
      expect(z.label, '2.4×');
    });

    test('unlit pills read like the iOS camera', () {
      expect(CameraZoom.presetLabel(0.5), '.5');
      expect(CameraZoom.presetLabel(1), '1×');
      expect(CameraZoom.presetLabel(2), '2');
    });

    test('double tap toggles 1x and 2x', () {
      final z = single();
      expect(z.toggle(), isTrue);
      expect(z.level, 2);
      expect(z.toggle(), isTrue);
      expect(z.level, 1);
      z.select(3);
      z.toggle();
      expect(z.level, 1, reason: 'from past 2x it comes back to 1x');
    });
  });
}
