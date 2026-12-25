import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/camera/dog_aim.dart';
import 'package:pawid/core/camera/snout_camera.dart';
import 'package:pawid/core/images/dog_vision.dart';
import 'package:pawid/core/theme/app_theme.dart';

import '../../fakes/spoken.dart';

Duration ms(int v) => Duration(milliseconds: v);

void main() {
  test('where the dog is, then how far, then good', () {
    DogAim at(double x, double y, double area) => aimOf((area: area, x: x, y: y));
    expect(at(0.5, 0.5, 0), DogAim.none);
    expect(at(0.1, 0.5, 0.05), DogAim.left);
    expect(at(0.9, 0.5, 0.3), DogAim.right);
    expect(at(0.5, 0.1, 0.05), DogAim.high);
    expect(at(0.5, 0.9, 0.05), DogAim.low);
    expect(at(0.5, 0.5, 0.05), DogAim.far);
    expect(at(0.5, 0.5, 0.1), DogAim.good);
  });

  test('the largest sure dog and where its middle is', () {
    expect(
      liveDog({
        'available': true,
        'dogs': [
          {'area': 0.1, 'confidence': 0.9, 'x': 0.1, 'y': 0.2},
          {'area': 0.3, 'confidence': 0.9, 'x': 0.8, 'y': 0.6},
          {'area': 0.9, 'confidence': 0.1, 'x': 0.5, 'y': 0.5},
        ],
      }),
      (area: 0.3, x: 0.8, y: 0.6),
    );
    expect(liveDog({'available': true, 'dogs': <Object?>[]})?.area, 0);
    expect(liveDog({'available': false}), isNull);
  });

  group('what is said', () {
    late AimVoice voice;
    setUp(() => voice = AimVoice());

    /// Feeds [aim] every 180 ms from [from] to [to]; the times it spoke.
    List<int> feed(DogAim aim, int from, int to) => [
          for (var t = from; t <= to; t += 180)
            if (voice.frame(aim, at: ms(t))) t,
        ];

    test('an aim that holds is said once', () {
      expect(feed(DogAim.left, 0, 3000), hasLength(1));
      expect(voice.said, DogAim.left);
    });

    test('a dog running through is not said', () {
      expect(feed(DogAim.left, 0, 360), isEmpty);
      expect(feed(DogAim.good, 540, 900), isEmpty);
      expect(feed(DogAim.right, 1080, 1440), isEmpty);
    });

    test('a missed frame does not start it over', () {
      voice
        ..frame(DogAim.far, at: ms(0))
        ..frame(DogAim.far, at: ms(180))
        ..frame(DogAim.none, at: ms(360));
      expect(voice.frame(DogAim.far, at: ms(540)), isTrue);
    });

    test('never two things within 1.8 s', () {
      final first = feed(DogAim.left, 0, 1000).single;
      final second = feed(DogAim.good, 1080, 5000).single;
      expect(second - first, greaterThanOrEqualTo(1800));
    });

    test('a dog that left is said to be gone', () {
      feed(DogAim.good, 0, 1000);
      expect(feed(DogAim.none, 1080, 5000), hasLength(1));
      expect(voice.said, DogAim.none);
    });
  });

  testWidgets('the chip says where the dog is; the words on it stay',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final aim = ValueNotifier(DogAim.none);
    addTearDown(aim.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: Material(child: LiveDogChip(dogInFrame: true, aim: aim)),
    ));
    expect(announced(tester), [CameraWords.noDogYet]);
    for (final (now, words) in [
      (DogAim.left, 'Dog on the left'),
      (DogAim.right, 'Dog on the right'),
      (DogAim.high, 'Dog near the top'),
      (DogAim.low, 'Dog near the bottom'),
      (DogAim.far, 'Dog far away, move closer'),
      (DogAim.good, 'Dog in frame'),
    ]) {
      aim.value = now;
      await tester.pump();
      expect(announced(tester), [words]);
      expect(find.text('DOG IN FRAME'), findsOneWidget);
    }
    semantics.dispose();
  });
}
