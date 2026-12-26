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
import 'package:pawid/core/location/scan_place.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/scan/application/area_round.dart';
import 'package:pawid/features/scan/application/pick_round.dart';
import 'package:pawid/features/scan/application/scan_controller.dart';

/// The scan flow's half of ADR-0025: the phone answers a photo with no usable
/// dog itself, sends a found dog as a crop with its box, and "Check it anyway"
/// goes back to sending the whole photo.

final _photo = Uint8List.fromList(utf8.encode('WHOLE-PHOTO'));
final _cropBytes = Uint8List.fromList(utf8.encode('CROPPED-DOG'));
const _overLimit =
    '{"error":{"code":"RATE_LIMITED","message":"Try again tomorrow."}}';
const _noDog = '{"error":{"code":"NO_DOG_DETECTED","message":"No dog."}}';
const _box = DogBox(x: 0.2, y: 0.2, w: 0.5, h: 0.5, confidence: 0.9);

class _Auth implements AuthRepository {
  @override
  Future<String?> idToken({bool forceRefresh = false}) async => 'token';

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Dogs implements DogRepository {
  _Dogs([this.list]);

  /// The person's own dogs.
  final Stream<List<Dog>>? list;

  /// Reads of the whole list: 200 dogs, each with its photo.
  int wholeListReads = 0;

  @override
  Stream<List<Dog>> watchDogs() {
    wholeListReads++;
    return Stream.value(const []);
  }

  @override
  Stream<List<Dog>> watchMyDogs(String uid) =>
      uid == 'me' ? list ?? Stream.value(const []) : Stream.value(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _NoLocation implements LocationService {
  @override
  Future<ScanPlace?> currentPlace() async => null;
}

/// A phone that knows where it is, and counts how often it was asked.
class _Here implements LocationService {
  int asked = 0;

  @override
  Future<ScanPlace?> currentPlace() async {
    asked++;
    return ScanPlace.ofCell('tdr1y');
  }
}

/// A phone that is in the street first, and at home when asked again.
class _Walking implements LocationService {
  static const _cells = ['tdr1v9qp', 'ttnfv0gs'];
  int asked = 0;

  @override
  Future<ScanPlace?> currentPlace() async => ScanPlace.ofCell(_cells[asked++]);
}

/// A phone that can't tell where it is.
class _Lost implements LocationService {
  int asked = 0;

  @override
  Future<ScanPlace?> currentPlace() async {
    asked++;
    return null;
  }
}

class _Exact implements LocationService {
  @override
  Future<ScanPlace?> currentPlace() async => ScanPlace.ofCell('tdr1v9qp');
}

/// The area can't be read, and that is known before or after the service has
/// answered about the photo.
enum _Unread { beforeTheAnswer, afterTheAnswer }

class _Harness {
  _Harness(DogCheck check,
      {ScanUpload? crop,
      LocationService? location,
      bool picks = false,
      bool overLimit = false,
      bool noDog = false,
      _Unread? unread,
      Stream<List<Dog>>? dogs})
      : vision = FakeDogVision(check),
        repo = _Dogs(dogs) {
    container = ProviderContainer(
      overrides: [
        dogVisionProvider.overrideWithValue(vision),
        scanCropperProvider.overrideWithValue((request) async {
          cropRequests.add(request);
          return crop;
        }),
        locationServiceProvider.overrideWithValue(location ?? _NoLocation()),
        dogRepositoryProvider.overrideWithValue(repo),
        currentUserProvider
            .overrideWithValue(const AppUser(uid: 'me', displayName: 'Asha')),
        pickRoundProvider.overrideWithValue((offer, place, known) async {
          rounds.add(place);
          return PickRound(offer: offer, options: const [], place: place);
        }),
        // Round 7 (AI_MATCHING off): the round is the area's dogs and the
        // photo goes up under a label ticket. Waiting for the ticket here is
        // what puts the upload in [sent].
        areaRoundProvider.overrideWithValue((place, known, ticketLater) async {
          rounds.add(place);
          this.known = known;
          if (unread == _Unread.afterTheAnswer) {
            await ticketLater.then<void>((_) {}, onError: (Object _) {});
          }
          if (unread != null) throw const AreaUnread();
          // The real round never waits: a limit is told once it comes.
          if (!overLimit) await ticketLater;
          return PickRound(
            offer: const PickOffer(area: {}, candidates: [], modelId: ''),
            options: const [],
            place: place,
            ticketLater: ticketLater,
          );
        }),
        aiClientProvider.overrideWithValue(
          AiClient(
            MockClient((request) async {
              sent.add(latin1.decode(request.bodyBytes));
              if (overLimit) return http.Response(_overLimit, 429);
              if (noDog) return http.Response(_noDog, 422);
              return http.Response(
                jsonEncode({
                  'detection': {'found': true},
                  'match': {'band': 'low', 'candidates': <Object>[]},
                  'pipelineVersion': 'test',
                  if (picks) 'modelId': 'm1',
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
  final _Dogs repo;

  /// The dogs the round was handed.
  List<Dog>? known;
  late final ProviderContainer container;
  final List<String> sent = [];
  final List<ScanPlace?> rounds = [];
  final List<ScanCropRequest> cropRequests = [];

  Future<ScanResult?> scan({bool forceServer = false}) async {
    await container
        .read(scanControllerProvider.notifier)
        .analyze(_photo, place: ScanPlace.ofCell('tdr1v'), forceServer: forceServer);
    return container.read(scanControllerProvider).value;
  }

  /// A scan sent to the server, located the way the screen locates it.
  Future<ScanResult?> scanAt({
    ScanPlace? place,
    bool askLocation = true,
    ScanSource source = ScanSource.camera,
    Future<ScanPlace?> Function()? askPlace,
  }) async {
    await container.read(scanControllerProvider.notifier).analyze(
          _photo,
          place: place,
          askLocation: askLocation,
          askPlace: askPlace,
          source: source,
          forceServer: true,
        );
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

  test('a dog list that fails to load does not fail the scan (H7)', () async {
    final h = _Harness(const DogCheck.unavailable(),
        dogs: Stream.error(StateError('cache read failed')));
    addTearDown(h.container.dispose);
    final result = await h.scan();
    expect(result?.round, isNotNull);
    expect(h.container.read(scanControllerProvider).hasError, isFalse);
  });

  test('a scan reads the person\'s own dogs, never the whole list (BUG-015)',
      () async {
    const mine = Dog(
      id: 'mine',
      name: 'Fofo',
      status: 'active',
      sex: 'unknown',
      ageBand: 'adult',
      earNotch: 'unsure',
      collar: 'unsure',
      temperamentTags: [],
      registeredBy: 'me',
    );
    final h = _Harness(const DogCheck.unavailable(),
        dogs: Stream.value(const [mine]));
    addTearDown(h.container.dispose);
    await h.scan();
    expect(h.repo.wholeListReads, 0);
    expect(h.known?.map((d) => d.id), ['mine']);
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

  // ADR-0029: where the scan says it is. Only a geohash-5 cell is ever sent.
  group('scan location', () {
    test('a camera scan sends the phone\'s cell', () async {
      final here = _Here();
      final h = _Harness(const DogCheck(verdict: DogVerdict.noDog), location: here);
      addTearDown(h.container.dispose);
      await h.scanAt();
      expect(here.asked, 1);
      expect(h.sent.single, contains('name="geohash"'));
      expect(h.sent.single, contains('tdr1y'));
    });

    test('a camera scan with location denied still scans, unlocated', () async {
      final h = _Harness(const DogCheck(verdict: DogVerdict.noDog));
      addTearDown(h.container.dispose);
      final r = await h.scanAt();
      expect(r, isNotNull);
      expect(r!.outcome, isNot(ScanOutcome.rejected));
      expect(h.sent.single, isNot(contains('name="geohash"')));
    });

    test('a gallery photo sends its own cell, not the phone\'s', () async {
      final here = _Here();
      final h = _Harness(const DogCheck(verdict: DogVerdict.noDog), location: here);
      addTearDown(h.container.dispose);
      await h.scanAt(place: ScanPlace.ofCell('ttnfv'), askLocation: false);
      expect(here.asked, 0);
      expect(h.sent.single, contains('ttnfv'));
      expect(h.sent.single, isNot(contains('tdr1y')));
    });

    test('a gallery photo without GPS sends no location at all', () async {
      final here = _Here();
      final h = _Harness(const DogCheck(verdict: DogVerdict.noDog), location: here);
      addTearDown(h.container.dispose);
      await h.scanAt(askLocation: false);
      expect(here.asked, 0);
      expect(h.sent.single, isNot(contains('name="geohash"')));
    });
  });

  // ADR-0031: only a camera scan can record a meet on the pack board, and the
  // service counts a missing field as camera, so the app always says which.
  group('scan source', () {
    test('a camera scan says source=camera', () async {
      final h = _Harness(const DogCheck(verdict: DogVerdict.noDog));
      addTearDown(h.container.dispose);
      await h.scanAt();
      expect(h.sent.single, contains('name="source"'));
      expect(h.sent.single, matches(RegExp(r'name="source"\r\n\r\ncamera')));
    });

    test('a gallery photo says source=gallery', () async {
      final h = _Harness(const DogCheck(verdict: DogVerdict.noDog));
      addTearDown(h.container.dispose);
      await h.scanAt(askLocation: false, source: ScanSource.gallery);
      expect(h.sent.single, matches(RegExp(r'name="source"\r\n\r\ngallery')));
    });

    test('a phone-checked crop still says where it came from', () async {
      final h = _Harness(
        const DogCheck(verdict: DogVerdict.dog, box: _box),
        crop: ScanUpload(jpeg: _cropBytes, clientDetection: '{}'),
      );
      addTearDown(h.container.dispose);
      await h.scan();
      expect(h.sent.single, matches(RegExp(r'name="source"\r\n\r\ncamera')));
    });
  });

  group('where the dog was (ADR-0038)', () {
    const check = DogCheck(verdict: DogVerdict.noDog);

    test('asked when nothing else says, and only the area is sent', () async {
      final h = _Harness(check, picks: true);
      addTearDown(h.container.dispose);
      final result = await h.scanAt(
          askPlace: () async => ScanPlace.ofCell('tdr1v9qp'));
      expect(h.sent.single, contains('tdr1v'));
      expect(h.sent.single, isNot(contains('tdr1v9')));
      expect(h.rounds.single?.isExact, isTrue);
      expect(result?.round, isNotNull);
    });

    test('not asked when the phone knows', () async {
      final h = _Harness(check, location: _Exact(), picks: true);
      addTearDown(h.container.dispose);
      await h.scanAt(askPlace: () async => fail('asked'));
      expect(h.sent.single, isNot(contains('tdr1v9')));
      expect(h.rounds.single?.isExact, isTrue);
    });

    test('tried again later, a photo is still where it was taken (sb49)',
        () async {
      final h = _Harness(check, location: _Walking(), picks: true);
      addTearDown(h.container.dispose);
      await h.scanAt();
      await h.scanAt(); // "Try again": the same photo, from somewhere else
      expect(h.rounds.map((p) => p?.geohash), ['tdr1v', 'tdr1v']);
      expect(h.sent.last, isNot(contains('ttnfv')));
    });

    test('the spot the person put on the map stays too (sb49)', () async {
      final h = _Harness(check, picks: true);
      addTearDown(h.container.dispose);
      await h.scanAt(askPlace: () async => ScanPlace.ofCell('tdr1v9qp'));
      await h.scanAt(askPlace: () async => fail('asked twice'));
      expect(h.rounds.map((p) => p?.geohash), ['tdr1v', 'tdr1v']);
    });

    test('a place never found: the person is asked, not the phone (sb49)',
        () async {
      final phone = _Lost();
      final h = _Harness(check, location: phone, picks: true);
      addTearDown(h.container.dispose);
      await h.scanAt(askPlace: () async => null);
      await h.scanAt(askPlace: () async => ScanPlace.ofCell('tdr1v9qp'));
      expect(phone.asked, 1);
      expect(h.rounds.map((p) => p?.geohash), [null, 'tdr1v']);
    });

    test('the next photo asks the phone again (sb49)', () async {
      final h = _Harness(check, location: _Walking(), picks: true);
      addTearDown(h.container.dispose);
      await h.scanAt();
      await h.container.read(scanControllerProvider.notifier).analyze(
          Uint8List.fromList(utf8.encode('ANOTHER')),
          forceServer: true);
      expect(h.rounds.map((p) => p?.geohash), ['tdr1v', 'ttnfv']);
    });

    test('not asked about a photo the phone turned down', () async {
      final h = _Harness(check, picks: true);
      addTearDown(h.container.dispose);
      await h.container.read(scanControllerProvider.notifier).analyze(_photo,
          askPlace: () async => fail('asked'));
      expect(h.sent, isEmpty);
    });

    test('skipped: the scan goes without a place', () async {
      final h = _Harness(check, picks: true);
      addTearDown(h.container.dispose);
      final result = await h.scanAt(askPlace: () async => null);
      expect(h.sent.single, isNot(contains('geohash')));
      expect(result?.round, isNotNull);
    });

    test('the round does not depend on the service knowing picks', () async {
      final h = _Harness(check);
      addTearDown(h.container.dispose);
      expect((await h.scanAt())?.round, isNotNull);
      expect(h.rounds, hasLength(1));
    });
  });

  test('over the scan limit the dogs around are still there (sb47)', () async {
    final h = _Harness(const DogCheck(verdict: DogVerdict.dog, box: _box),
        overLimit: true);
    addTearDown(h.container.dispose);
    final round = (await h.scanAt())?.round;
    await pumpEventQueue();
    expect(h.container.read(scanControllerProvider).value?.round, isNotNull);
    await expectLater(round!.ticketLater, throwsA(isA<ScanLimitException>()));
  });

  for (final unread in _Unread.values) {
    test('an area that can\'t be read is an error (${unread.name})', () async {
      final h = _Harness(const DogCheck(verdict: DogVerdict.dog, box: _box),
          unread: unread);
      addTearDown(h.container.dispose);
      await h.scanAt();
      await pumpEventQueue();
      expect(h.container.read(scanControllerProvider).error, isA<AreaUnread>());
    });

    test('... but a photo with no dog in it is told that (${unread.name})',
        () async {
      final h = _Harness(const DogCheck(verdict: DogVerdict.dog, box: _box),
          unread: unread, noDog: true);
      addTearDown(h.container.dispose);
      await h.scanAt();
      await pumpEventQueue();
      final state = h.container.read(scanControllerProvider);
      expect(state.hasError, isFalse);
      expect(state.value?.rejectionReason, RejectionReason.noDog);
    });
  }

  test('an answer that lands after a reset (Scan tapped again) is dropped',
      () async {
    final h = _Harness(const DogCheck(verdict: DogVerdict.noDog));
    addTearDown(h.container.dispose);
    final sub = h.container.listen(scanControllerProvider, (_, _) {});
    addTearDown(sub.close);
    final notifier = h.container.read(scanControllerProvider.notifier);
    final late = notifier.analyze(_photo, place: ScanPlace.ofCell('tdr1v'));
    notifier.reset();
    await late;
    final state = h.container.read(scanControllerProvider);
    expect(state.isLoading, isFalse);
    expect(state.value, isNull, reason: 'the fresh scan stays empty');
  });
}
