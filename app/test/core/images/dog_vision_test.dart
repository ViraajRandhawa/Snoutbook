import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/images/dog_vision.dart';

Map<String, Object?> dog({
  double x = 0.2,
  double y = 0.2,
  double w = 0.5,
  double h = 0.5,
  double confidence = 0.9,
  double lapVar = 15,
}) =>
    {'x': x, 'y': y, 'w': w, 'h': h, 'confidence': confidence, 'lapVar': lapVar};

Map<String, Object?> answer(List<Object?> dogs, [List<Object?> faces = const []]) =>
    {'available': true, 'dogs': dogs, 'faces': faces};

void main() {
  group('evaluateVision', () {
    test('no answer, or not available, is unavailable', () {
      expect(evaluateVision(null).verdict, DogVerdict.unavailable);
      expect(evaluateVision({'available': false}).verdict, DogVerdict.unavailable);
      expect(evaluateVision({'available': true}).verdict, DogVerdict.unavailable);
    });

    test('no dog, or only dogs below the Vision floor, is noDog', () {
      expect(evaluateVision(answer([])).verdict, DogVerdict.noDog);
      final weak = evaluateVision(answer([dog(confidence: kVisionMinDogConfidence - 0.01)]));
      expect(weak.verdict, DogVerdict.noDog);
      expect(weak.box, isNull);
      expect(weak.isRejection, isTrue);
    });

    test('a big sharp dog is a dog', () {
      final r = evaluateVision(answer([dog()]));
      expect(r.verdict, DogVerdict.dog);
      expect(r.box, const DogBox(x: 0.2, y: 0.2, w: 0.5, h: 0.5, confidence: 0.9));
      expect(r.sharpness, closeTo(15 / kSharpnessVarFullScale, 1e-9));
      expect(r.isRejection, isFalse);
    });

    test('too small mirrors the server: box area below 10% of the frame', () {
      expect(evaluateVision(answer([dog(w: 0.3, h: 0.3)])).verdict, DogVerdict.tooSmall);
      expect(evaluateVision(answer([dog(w: 0.32, h: 0.32)])).verdict, DogVerdict.dog);
    });

    test('too blurry mirrors the server: lapVar / 20 below 0.15', () {
      expect(evaluateVision(answer([dog(lapVar: 2.9)])).verdict, DogVerdict.tooBlurry);
      expect(evaluateVision(answer([dog(lapVar: 3.1)])).verdict, DogVerdict.dog);
      expect(evaluateVision(answer([dog(lapVar: 400)])).sharpness, 1.0);
    });

    test('several dogs: the primary is highest confidence x area', () {
      final r = evaluateVision(answer([
        dog(x: 0, y: 0, w: 0.4, h: 0.4, confidence: 0.99), // 0.158
        dog(x: 0.5, y: 0.5, w: 0.5, h: 0.5, confidence: 0.7), // 0.175
      ]));
      expect(r.box!.x, 0.5);
    });

    test('malformed dogs are skipped, not fatal', () {
      final r = evaluateVision(answer([
        'nope',
        {'x': 'a', 'y': 0, 'w': 1, 'h': 1, 'confidence': 1, 'lapVar': 9},
        dog(x: 1.5),
        dog(),
      ]));
      expect(r.verdict, DogVerdict.dog);
      expect(r.box!.x, 0.2);
    });

    test('face: best source inside the primary box wins', () {
      final r = evaluateVision(answer([
        dog(),
      ], [
        {'x': 0.4, 'y': 0.35, 'source': 'ears'},
        {'x': 0.45, 'y': 0.4, 'source': 'nose'},
        {'x': 0.95, 'y': 0.95, 'source': 'nose'}, // another animal, outside
        {'x': 0.42, 'y': 0.38, 'source': 'eyes'},
      ]));
      expect(r.face, const FacePoint(x: 0.45, y: 0.4, source: FacePointSource.nose));
    });

    test('face: no joint inside the box falls back to the box estimate', () {
      final r = evaluateVision(answer([dog()], [
        {'x': 0.9, 'y': 0.9, 'source': 'nose'},
        {'x': 0.3, 'y': 0.3, 'source': 'whiskers'},
      ]));
      expect(r.face!.source, FacePointSource.box);
      expect(r.face!.x, closeTo(0.45, 1e-9));
      expect(r.face!.y, closeTo(0.35, 1e-9));
    });

    test('a rejected-but-found dog still carries its box and face (register uses them)', () {
      final r = evaluateVision(answer([dog(lapVar: 0)]));
      expect(r.verdict, DogVerdict.tooBlurry);
      expect(r.box, isNotNull);
      expect(r.face, isNotNull);
    });
  });

  group('ChannelDogVision', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final jpeg = Uint8List.fromList([1, 2, 3]);

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(ChannelDogVision.channel, null);
    });

    test('off iOS it never touches the channel', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      var called = false;
      messenger.setMockMethodCallHandler(ChannelDogVision.channel, (call) async {
        called = true;
        return null;
      });
      expect((await const ChannelDogVision().check(jpeg)).verdict, DogVerdict.unavailable);
      expect(called, isFalse);
    });

    test('on iOS it sends the photo and the gate pad, and evaluates the answer', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      MethodCall? seen;
      messenger.setMockMethodCallHandler(ChannelDogVision.channel, (call) async {
        seen = call;
        return answer([dog()]);
      });
      final r = await const ChannelDogVision().check(jpeg);
      expect(r.verdict, DogVerdict.dog);
      expect(seen!.method, 'inspect');
      final args = seen!.arguments as Map<Object?, Object?>;
      expect(args['jpeg'], jpeg);
      expect(args['pad'], kCropPadFraction);
    });

    test('a platform error is unavailable', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      messenger.setMockMethodCallHandler(ChannelDogVision.channel, (call) async {
        throw PlatformException(code: 'VISION_FAILED');
      });
      expect((await const ChannelDogVision().check(jpeg)).verdict, DogVerdict.unavailable);
    });

    test('no native side (older build) is unavailable', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect((await const ChannelDogVision().check(jpeg)).verdict, DogVerdict.unavailable);
    });
  });

  test('FakeDogVision answers its result and records calls', () async {
    final fake = FakeDogVision(const DogCheck(verdict: DogVerdict.noDog));
    final r = await fake.check(Uint8List(1));
    expect(r.verdict, DogVerdict.noDog);
    expect(fake.calls, hasLength(1));
  });

  group('liveDogArea (the camera chip)', () {
    test('null when Vision was not there', () {
      expect(liveDogArea(null), isNull);
      expect(liveDogArea({'available': false}), isNull);
      expect(liveDogArea({'available': true}), isNull);
    });

    test('0 when no dog', () {
      expect(liveDogArea({'available': true, 'dogs': <Object?>[]}), 0);
    });

    test('the largest confident dog', () {
      expect(
        liveDogArea({
          'available': true,
          'dogs': [
            {'area': 0.05, 'confidence': 0.9},
            {'area': 0.4, 'confidence': 0.2},
            {'area': 0.2, 'confidence': 0.8},
            {'area': 'x', 'confidence': 0.8},
            'junk',
          ],
        }),
        0.2,
      );
    });
  });
}
