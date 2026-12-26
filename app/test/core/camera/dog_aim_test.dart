import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/camera/dog_aim.dart';
import 'package:pawid/core/camera/snout_camera.dart';
import 'package:pawid/core/images/dog_vision.dart';
import 'package:pawid/core/theme/app_theme.dart';

import '../../fakes/small_phone.dart';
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

  test('a dog on a line stays on its side of it', () {
    LiveDog at(double x, {double area = 0.3}) => (area: area, x: x, y: 0.5);
    expect(aimOf(at(0.31)), DogAim.good);
    expect(aimOf(at(0.31), was: DogAim.left), DogAim.left);
    expect(aimOf(at(0.37), was: DogAim.left), DogAim.good);
    expect(aimOf(at(0.5, area: 0.11), was: DogAim.far), DogAim.far);
    expect(aimOf(at(0.5, area: 0.13), was: DogAim.far), DogAim.good);
    // Never "in frame" for a dog the scan would call too far away.
    expect(aimOf(at(0.5, area: 0.099), was: DogAim.good), DogAim.far);
  });

  test('held sideways there is no side, only near or far', () {
    final dog = liveDog({
      'available': true,
      'dogs': [
        {'area': 0.05, 'confidence': 0.9},
      ],
    });
    expect(aimOf(dog!), DogAim.far);
  });

  group('what is said', () {
    late AimVoice voice;
    setUp(() => voice = AimVoice());

    LiveDog dog(DogAim aim) => switch (aim) {
          DogAim.none => (area: 0, x: 0.5, y: 0.5),
          DogAim.left => (area: 0.3, x: 0.1, y: 0.5),
          DogAim.right => (area: 0.3, x: 0.9, y: 0.5),
          DogAim.high => (area: 0.3, x: 0.5, y: 0.1),
          DogAim.low => (area: 0.3, x: 0.5, y: 0.9),
          DogAim.far => (area: 0.05, x: 0.5, y: 0.5),
          DogAim.good => (area: 0.3, x: 0.5, y: 0.5),
        };

    /// Feeds [aim] every 180 ms from [from] to [to]; the times it spoke.
    List<int> feed(DogAim aim, int from, int to) => [
          for (var t = from; t <= to; t += 180)
            if (voice.frame(dog(aim), at: ms(t))) t,
        ];

    test('an aim that holds is said once', () {
      expect(feed(DogAim.left, 0, 3000), hasLength(1));
      expect(voice.said, DogAim.left);
    });

    test('a dog running through is not said', () {
      expect(feed(DogAim.left, 0, 360), isEmpty);
      expect(feed(DogAim.good, 540, 720), isEmpty);
      expect(feed(DogAim.none, 900, 3000), isEmpty);
    });

    test('a missed frame does not start it over', () {
      voice
        ..frame(dog(DogAim.far), at: ms(0))
        ..frame(dog(DogAim.far), at: ms(180))
        ..frame(dog(DogAim.none), at: ms(360));
      expect(voice.frame(dog(DogAim.far), at: ms(540)), isTrue);
    });

    test('a dog that never holds still is said all the same', () {
      final spoke = [
        for (var i = 0; i < 12; i++)
          if (voice.frame(dog(i.isEven ? DogAim.left : DogAim.good), at: ms(i * 180)))
            i * 180,
      ];
      expect(spoke, hasLength(1));
      expect(spoke.single, inInclusiveRange(1000, 1200));
      expect(voice.said, isNot(DogAim.none));
    });

    test('a dog sitting on a line is said once, not back and forth', () {
      var spoke = 0;
      for (var i = 0; i < 60; i++) {
        final now = (area: i.isEven ? 0.098 : 0.102, x: 0.5, y: 0.5);
        if (voice.frame(now, at: ms(i * 180))) spoke++;
      }
      expect(spoke, 1);
      expect(voice.said, DogAim.far);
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

    test('no frames at all: what was said is taken back', () {
      feed(DogAim.good, 0, 1000);
      expect(voice.said, DogAim.good);
      expect(voice.waiting, isTrue);
      final gone = [
        for (var t = 1220; t <= 5000; t += 320)
          if (voice.tick(ms(t))) t,
      ];
      expect(gone, hasLength(1));
      expect(voice.said, DogAim.none);
      expect(voice.waiting, isFalse);
    });
  });

  testWidgets('the chip fits the picture at the largest text (sb52)',
      (tester) async {
    smallPhoneLargestText(tester);
    for (final dog in [true, false]) {
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        home: Center(
          child: SizedBox(
            width: 280,
            child: Center(child: LiveDogChip(dogInFrame: dog)),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final words = tester.getRect(
          find.text((dog ? CameraWords.dogInFrame : CameraWords.noDogYet)
              .toUpperCase()));
      expect(words.left, greaterThanOrEqualTo(20));
      expect(words.right, lessThanOrEqualTo(300));
    }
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
