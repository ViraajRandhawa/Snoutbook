import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/core/images/dog_crop.dart';
import 'package:pawid/core/images/dog_vision.dart';
import 'package:pawid/core/location/location_service.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/features/scan/application/scan_controller.dart';

/// The scan flow's half of ADR-0025: the phone answers a photo with no usable
/// dog itself, sends a found dog as a crop with its box, and "Check it anyway"
/// goes back to sending the whole photo.

final _photo = Uint8List.fromList(utf8.encode('WHOLE-PHOTO'));
final _cropBytes = Uint8List.fromList(utf8.encode('CROPPED-DOG'));
const _box = DogBox(x: 0.2, y: 0.2, w: 0.5, h: 0.5, confidence: 0.9);

class _Auth implements AuthRepository {
  @override
  Future<String?> idToken({bool forceRefresh = false}) async => 'token';

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Dogs implements DogRepository {
  @override
  Stream<List<Dog>> watchDogs() => Stream.value(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _NoLocation implements LocationService {
  @override
  Future<String?> currentGeohash() async => null;
}

class _Harness {
  _Harness(DogCheck check, {ScanUpload? crop})
      : vision = FakeDogVision(check) {
    container = ProviderContainer(
      overrides: [
        dogVisionProvider.overrideWithValue(vision),
        scanCropperProvider.overrideWithValue((request) async {
          cropRequests.add(request);
          return crop;
        }),
        locationServiceProvider.overrideWithValue(_NoLocation()),
        dogRepositoryProvider.overrideWithValue(_Dogs()),
        aiClientProvider.overrideWithValue(
          AiClient(
            MockClient((request) async {
              sent.add(latin1.decode(request.bodyBytes));
              return http.Response(
                jsonEncode({
                  'detection': {'found': true},
                  'match': {'band': 'low', 'candidates': <Object>[]},
                  'pipelineVersion': 'test',
                }),
                200,
              );
            }),
            const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
            _Auth(),
          ),
        ),
      ],
    );
  }

  final FakeDogVision vision;
  late final ProviderContainer container;
  final List<String> sent = [];
  final List<ScanCropRequest> cropRequests = [];

  Future<ScanResult?> scan({bool forceServer = false}) async {
    await container
        .read(scanControllerProvider.notifier)
        .analyze(_photo, geohash: 'tdr1', forceServer: forceServer);
    return container.read(scanControllerProvider).value;
  }
}

void main() {
  for (final (verdict, reason) in [
    (DogVerdict.noDog, RejectionReason.noDog),
    (DogVerdict.tooSmall, RejectionReason.tooSmall),
    (DogVerdict.tooBlurry, RejectionReason.tooBlurry),
  ]) {
    test('$verdict on the phone is answered at once, nothing uploaded', () async {
      final h = _Harness(DogCheck(verdict: verdict));
      addTearDown(h.container.dispose);
      final r = await h.scan();
      expect(r!.outcome, ScanOutcome.rejected);
      expect(r.rejectionReason, reason);
      expect(r.checkedOnDevice, isTrue);
      expect(h.sent, isEmpty);
    });
  }

  test('a dog found on the phone is sent as a crop with clientDetection', () async {
    final h = _Harness(
      const DogCheck(verdict: DogVerdict.dog, box: _box),
      crop: ScanUpload(jpeg: _cropBytes, clientDetection: '{"source":"apple-vision"}'),
    );
    addTearDown(h.container.dispose);
    final r = await h.scan();
    expect(r!.outcome, isNot(ScanOutcome.rejected));
    expect(r.checkedOnDevice, isFalse);
    expect(h.cropRequests.single.box, _box);
    expect(h.cropRequests.single.jpeg, _photo);
    final body = h.sent.single;
    expect(body, contains('CROPPED-DOG'));
    expect(body, isNot(contains('WHOLE-PHOTO')));
    expect(body, contains('name="clientDetection"'));
    expect(body, contains('{"source":"apple-vision"}'));
  });

  test('check it anyway skips the phone and sends the whole photo', () async {
    final h = _Harness(const DogCheck(verdict: DogVerdict.noDog));
    addTearDown(h.container.dispose);
    final r = await h.scan(forceServer: true);
    expect(h.vision.calls, isEmpty);
    expect(r!.checkedOnDevice, isFalse);
    expect(h.sent.single, contains('WHOLE-PHOTO'));
    expect(h.sent.single, isNot(contains('clientDetection')));
  });

  test('unavailable (Android, old iOS, Vision error) is the old path', () async {
    final h = _Harness(const DogCheck.unavailable());
    addTearDown(h.container.dispose);
    await h.scan();
    expect(h.cropRequests, isEmpty);
    expect(h.sent.single, contains('WHOLE-PHOTO'));
    expect(h.sent.single, isNot(contains('clientDetection')));
  });

  test('a crop that fails sends the whole photo without a box', () async {
    final h = _Harness(const DogCheck(verdict: DogVerdict.dog, box: _box));
    addTearDown(h.container.dispose);
    await h.scan();
    expect(h.cropRequests, hasLength(1));
    expect(h.sent.single, contains('WHOLE-PHOTO'));
    expect(h.sent.single, isNot(contains('clientDetection')));
  });
}
