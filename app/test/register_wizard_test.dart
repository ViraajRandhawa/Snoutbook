import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:pawid/core/camera/camera_shot.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/core/images/dog_vision.dart';
import 'package:pawid/core/images/image_pipeline.dart';
import 'package:pawid/core/images/key_frame.dart';
import 'package:pawid/core/images/lost_photo.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/location/location_service.dart';
import 'package:pawid/core/location/place_trust.dart';
import 'package:pawid/core/location/scan_place.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/dogs/draft_photos.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/features/map/data/area_geocoder.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/data/place_namer.dart';
import 'package:pawid/features/map/presentation/location_picker.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/register/application/register_controller.dart';
import 'package:pawid/features/register/application/register_wizard_controller.dart';
import 'package:pawid/features/register/presentation/register_screen.dart';
import 'package:pawid/features/shell/application/tab_reset.dart';
import 'package:pawid/features/shell/presentation/main_shell.dart';

import 'fakes/fake_confirmation_repository.dart';

// F003-T8: the wizard state machine (unit) and the composed flow (widget),
// with fakes for capture + persistence — no camera, no Firebase.

Uint8List _fakePhoto([int seed = 0]) {
  final image = img.Image(width: 8, height: 8);
  img.fill(image, color: img.ColorRgb8(seed * 40 % 256, 100, 60));
  return Uint8List.fromList(img.encodeJpg(image));
}

/// A phone with a good fix: the cell is the right precision for the kind.
class _PinHere implements MapLocation {
  final asked = <DogKind>[];

  @override
  Future<MapAccess> access({required bool ask}) async => MapAccess.granted;

  @override
  Future<({double lat, double lon})?> roughPosition() async => null;

  @override
  Future<PinFix> pinCell(DogKind kind) async {
    asked.add(kind);
    return PinFix.cell(kind == DogKind.street ? 'tdr1v9qp' : 'tdr1v9pb');
  }
}

const _indiranagar = (lat: 12.9719, lon: 77.6412);
final _streetCell =
    encodeGeohash(_indiranagar.lat, _indiranagar.lon, precision: 8);

/// The phone's geocoder: knows Indiranagar, nothing else.
class _Geocoder implements AreaGeocoder {
  const _Geocoder();

  @override
  Future<({double lat, double lon})?> find(String area) async =>
      area.toLowerCase().startsWith('indiranagar') ? _indiranagar : null;
}

const _lajpat = (lat: 28.5677, lon: 77.2433);
const _havelock = (lat: 11.9761, lon: 92.9876);

/// The phone's position, or none until a test sets it.
class _FixedLocation implements LocationService {
  ScanPlace? place;

  @override
  Future<ScanPlace?> currentPlace() async => place;
}

/// The phone's reverse geocoder: an island south of 20°N, Delhi above it.
class _Namer implements PlaceNamer {
  const _Namer();

  @override
  Future<PlaceName?> nameOf(double lat, double lon) async => lat < 20
      ? (area: 'Havelock Island', city: '')
      : (area: 'Lajpat Nagar', city: 'Delhi');
}

/// A device that will not give a location — the common real case (permission
/// refused, location services off) and the only one available in a VM test.
/// A repository that also takes photos early, as Firestore's does (ADR-0045).
class _UploadingDogRepository extends _FakeDogRepository
    implements DraftPhotoStore {
  /// `dogId/photoId` of every draft that reached "the server".
  final List<String> sent = [];
  final List<String> deleted = [];

  /// While set, every draft write waits for it.
  Completer<void>? hold;

  /// Bad Wi-Fi: every draft delete fails and the draft stays.
  bool loseDeletes = false;

  /// "Firestore": `dogId/photoId` -> photo doc, drafts and photos alike.
  final Map<String, Map<String, dynamic>> photoDocs = {};
  var _n = 0;

  /// What the dog's profile lists, through the app's own filter.
  List<String> profilePhotos(String dogId) => [
        for (final e in photoDocs.entries)
          if (e.key.startsWith('$dogId/') && isDogPhoto(e.value))
            e.key.substring(dogId.length + 1),
      ];

  @override
  Future<String> registerDog(DogDraft draft,
      {required String registeredBy, PhotoSaved? onPhotoSaved}) async {
    final id = await super.registerDog(draft,
        registeredBy: registeredBy, onPhotoSaved: onPhotoSaved);
    // The batch: drafts made the dog's photos, strays deleted.
    for (final p in draft.uploadedPhotoIds.whereType<String>()) {
      photoDocs['$id/$p']?.remove('draft');
    }
    for (final p in draft.strayDraftIds) {
      photoDocs.remove('$id/$p');
    }
    return id;
  }

  @override
  String newDraftPhotoId(String dogId) => 'draft-${++_n}';

  @override
  Future<void> uploadDraftPhoto(String dogId, String photoId, Uint8List bytes,
      {required String uploadedBy}) async {
    if (hold != null) await hold!.future;
    sent.add('$dogId/$photoId');
    photoDocs['$dogId/$photoId'] = {'type': 'body', 'draft': true};
  }

  @override
  Future<void> deleteDraftPhoto(String dogId, String photoId) async {
    if (loseDeletes) throw Exception('unavailable');
    deleted.add('$dogId/$photoId');
    photoDocs.remove('$dogId/$photoId');
  }

  @override
  Future<bool> dogExists(String dogId) async => saved.contains(dogId);
}

class _NoLocation implements LocationService {
  const _NoLocation();

  @override
  Future<ScanPlace?> currentPlace() async => null;
}

class _FakeDogRepository implements DogRepository {
  _FakeDogRepository({this.failFirstRegister = false});

  bool failFirstRegister;
  final List<DogDraft> registered = [];

  /// Photos after this many are "lost" (a later write failed).
  int? savedOnly;

  /// Awaited before photo `n` (1-based) is reported saved.
  Future<void> Function(int n)? photoGate;

  @override
  Stream<List<Dog>> watchDogs() => Stream.value(const []);

  @override
  Future<String> registerDog(
    DogDraft draft, {
    required String registeredBy,
    PhotoSaved? onPhotoSaved,
  }) async {
    final total = draft.bodyPhotos.length;
    for (var i = 1; i <= total; i++) {
      // A test can hold each photo's "server confirmation" open.
      if (photoGate != null) await photoGate!(i);
      if (failFirstRegister) break;
      if (savedOnly != null && i > savedOnly!) break;
      onPhotoSaved?.call(i, total);
    }
    if (failFirstRegister) {
      failFirstRegister = false;
      throw Exception('offline');
    }
    // Like Firestore: the same id writes the same document.
    final id = draft.dogId ?? 'new-id-${registered.length}';
    if (!saved.contains(id)) registered.add(draft);
    saved.add(id);
    return id;
  }

  /// Ids that exist in "Firestore".
  final Set<String> saved = {};

  @override
  Future<Dog?> getDog(String id) async => saved.contains(id)
      ? Dog(
          id: id,
          name: 'x',
          status: 'active',
          sex: 'unknown',
          ageBand: 'adult',
          earNotch: 'unsure',
          collar: 'unsure',
          temperamentTags: const [],
          registeredBy: 'me',
        )
      : null;

  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) => Stream.value(const []);

  @override
  Future<void> updateDetails(String dogId, DogDetails details,
      {HomePlace? place}) async {}

  @override
  Future<void> fixHome(String dogId, HomePlace? place,
      {String? areaLabel, String? city}) async {}

  @override
  Future<void> addBodyPhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy}) async {}

  @override
  Future<void> setKeyPhoto(String dogId,
      {required String photoId,
      required Uint8List photo,
      required KeyFrame frame}) async {}
  @override
  Future<void> setPhotoFrame(String dogId,
      {required String photoId, required KeyFrame frame}) async {}
  @override
  Future<void> archiveDog(String dogId) async {}
  @override
  Future<void> restoreDog(String dogId) async {}
  @override
  Future<bool> deleteDog(String dogId) async => false;
  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) => Stream.value(const []);
}

/// An [AiClient] pointed at nothing — every call short-circuits before auth or
/// the network. Stands in for "this build has no AI service configured", which
/// registration must survive unchanged.
AiClient _offlineAiClient() => AiClient(
      MockClient((_) async => http.Response('{}', 500)),
      const EnvConfig(env: AppEnv.dev, aiBaseUrl: ''),
      _UnusedAuthRepository(),
    );

class _UnusedAuthRepository implements AuthRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('auth is never reached with no base URL');
}

class _NoopUserRepository implements UserRepository {
  @override
  Future<void> ensureProfile(AppUser user) async {}

  @override
  Future<String?> displayNameOf(String uid) async => null;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

void main() {
  group('wizard state machine', () {
    late ProviderContainer container;
    late RegisterWizardController wizard;

    setUp(() {
      container = ProviderContainer(
        // The wizard asks the AI service for a breed suggestion when it leaves
        // the photos step (F-009). An AiClient with no base URL is the
        // "unconfigured build" path: `suggestBreed` returns null immediately
        // without touching auth or the network, which is exactly the behaviour
        // these state-machine tests want — the machine must work identically
        // whether or not a suggestion ever arrives.
        overrides: [aiClientProvider.overrideWithValue(_offlineAiClient())],
      );
      addTearDown(container.dispose);
      // Keep the autoDispose provider alive for the test's duration.
      container.listen(registerWizardProvider, (prev, next) {});
      wizard = container.read(registerWizardProvider.notifier);
    });

    WizardState state() => container.read(registerWizardProvider);

    void typed(String cell) => wizard.setPlace(
        areaLabel: 'Indiranagar',
        city: 'Bengaluru',
        cell: cell,
        source: PlaceSource.typed);

    test('Add needs two photos, a name, a kind and a place', () {
      expect(state().canAdd, isFalse);
      wizard.addBodyPhoto(_fakePhoto(1));
      wizard.setName('Laddu');
      typed('tdr1v9qp');
      expect(state().canAdd, isFalse, reason: 'one photo is not an identity');
      wizard.addBodyPhoto(_fakePhoto(2));
      expect(state().canAdd, isTrue);

      wizard.setName('  ');
      expect(state().canAdd, isFalse, reason: 'name is required');
      wizard.setName('Laddu');
      wizard.setNotes('x' * 281);
      expect(state().canAdd, isFalse, reason: 'notes cap is 280');
      wizard.setNotes('Lives by the tea stall');
      expect(state().canAdd, isTrue);
    });

    test('a new dog is a street dog unless someone says pet', () {
      expect(state().kind, DogKind.street);
      expect(state().onMap, isTrue);
      wizard.setKind(DogKind.pet);
      expect(state().onMap, isFalse, reason: 'pets start off the map');
    });

    test('photo count is capped at 5', () {
      for (var i = 0; i < 7; i++) {
        wizard.addBodyPhoto(_fakePhoto(i));
      }
      expect(state().bodyPhotos.length, WizardState.maxBodyPhotos);
    });

    test('toDraft carries everything the form captured', () {
      wizard
        ..addBodyPhoto(_fakePhoto(1))
        ..addBodyPhoto(_fakePhoto(2))
        ..setName('  Laddu  ')
        ..setSex('female')
        ..setAgeBand('puppy')
        ..setEarNotch('yes')
        ..setCollar('no')
        ..toggleTemperamentTag('friendly')
        ..toggleTemperamentTag('avoid')
        ..setNotes('Sweet but startles easily')
        ..setPlace(
            areaLabel: 'Koramangala',
            city: ' Bengaluru ',
            cell: 'tdr1v9qp',
            source: PlaceSource.typed);

      final draft = wizard.state.toDraft();
      expect(draft.details.name, 'Laddu');
      expect(draft.details.areaLabel, 'Koramangala');
      expect(draft.details.city, 'Bengaluru');
      expect(draft.placeSource, PlaceSource.typed);
      expect(draft.homeSource, HomeSource.area,
          reason: 'older builds still read homeSource');
      expect(draft.placeEvidence, isNull);
      expect(draft.details.sex, 'female');
      expect(draft.details.temperamentTags, ['friendly', 'avoid']);
      expect(draft.bodyPhotos, hasLength(2));
    });

    test('map: a street dog defaults on, a pet off, and one place serves both',
        () {
      expect(state().onMap, isTrue);
      typed('tdr1v9qp');
      var draft = state().toDraft();
      expect(draft.details.kind, DogKind.street);
      expect(draft.pinCell, 'tdr1v9qp');
      expect(draft.geohash, 'tdr1v', reason: 'the ~5 km area from the same fix');

      wizard.setShowOnMap(false);
      draft = state().toDraft();
      expect(draft.pinCell, isNull);
      expect(draft.geohash, 'tdr1v');

      // Changing kind starts again from that kind's default.
      wizard.setKind(DogKind.pet);
      expect(state().onMap, isFalse);
      typed('tdr1v9pb');
      expect(state().toDraft().pinCell, isNull);
      wizard.setShowOnMap(true);
      expect(state().toDraft().pinCell, 'tdr1v9pb');
    });

    test('abandoning the wizard (provider disposal) discards the draft', () async {
      wizard.addBodyPhoto(_fakePhoto());
      wizard.setName('Laddu');

      final fresh = ProviderContainer();
      addTearDown(fresh.dispose);
      // A new container stands in for "the route was left and re-entered".
      expect(fresh.read(registerWizardProvider).bodyPhotos, isEmpty);
      expect(fresh.read(registerWizardProvider).name, '');
    });
  });

  // Round 8 (ADR-0047): where the dog lives is worked out from the photos and
  // the phone, shown with how sure it is, and asked about when they disagree.
  group('where the dog lives', () {
    late ProviderContainer container;
    late _FixedLocation phone;

    setUp(() {
      phone = _FixedLocation();
      container = ProviderContainer(overrides: [
        aiClientProvider.overrideWithValue(_offlineAiClient()),
        locationServiceProvider.overrideWith((_) => phone),
        placeNamerProvider.overrideWithValue(const _Namer()),
      ]);
      addTearDown(container.dispose);
      container.listen(registerWizardProvider, (prev, next) {});
    });

    RegisterWizardController wizard() =>
        container.read(registerWizardProvider.notifier);
    WizardState state() => container.read(registerWizardProvider);

    CameraShot camera(int seed) => CameraShot(
        bytes: _fakePhoto(seed),
        source: ShotSource.camera,
        takenAt: DateTime.now());
    CameraShot gallery(int seed, ({double lat, double lon}) at) => CameraShot(
        bytes: _fakePhoto(seed),
        source: ShotSource.library,
        photoPlace: ScanPlace(lat: at.lat, lon: at.lon));

    test('camera shots and a sharp fix: HERE NOW, named on the phone',
        () async {
      phone.place = ScanPlace(
          lat: _lajpat.lat, lon: _lajpat.lon, accuracyMetres: 30, fromPhone: true);
      wizard().setShots([camera(1), camera(2)]);
      wizard().openDetails();
      await pumpEventQueue();
      expect(state().placeSource, PlaceSource.here);
      expect(state().placeSource!.chip, 'HERE NOW');
      expect(state().areaLabel, 'Lajpat Nagar');
      expect(state().city, 'Delhi');
      expect(state().locating, isFalse);
      final draft = state().toDraft();
      expect(draft.placeSource, PlaceSource.here);
      expect(draft.homeSource, HomeSource.here);
      expect(draft.geohash, encodeGeohash(_lajpat.lat, _lajpat.lon));
    });

    test('no location and no photo GPS: no place, Add stays off', () async {
      wizard().setShots([camera(1), camera(2)]);
      wizard().setName('Tim');
      wizard().openDetails();
      await pumpEventQueue();
      expect(state().place, isNull);
      expect(state().canAdd, isFalse);
    });

    test('Tim: photos from Havelock, phone in Delhi, asked under the row',
        () async {
      phone.place = ScanPlace(
          lat: _lajpat.lat, lon: _lajpat.lon, accuracyMetres: 300, fromPhone: true);
      wizard().setShots([gallery(1, _havelock), gallery(2, _havelock)]);
      wizard().setName('Tim');
      wizard().openDetails();
      await pumpEventQueue();
      expect(state().placeSource, PlaceSource.conflict);
      expect(state().placeSource!.chip, 'CHECK');
      expect(state().areaLabel, 'Lajpat Nagar', reason: 'the phone is kept');
      expect(state().questionName?.area, 'Havelock Island');
      expect(state().canAdd, isTrue,
          reason: 'an open question never blocks Add; it is stored as low');
      var draft = state().toDraft();
      expect(draft.placeSource, PlaceSource.conflict);
      expect(draft.placeEvidence,
          PlaceEvidence(source: PlaceSource.photo,
              geohash: encodeGeohash(_havelock.lat, _havelock.lon)));

      wizard().answerConflict(pickQuestion: true);
      expect(state().placeSource, PlaceSource.photo);
      expect(state().question, isNull);
      expect(state().areaLabel, 'Havelock Island');
      draft = state().toDraft();
      expect(draft.geohash, encodeGeohash(_havelock.lat, _havelock.lon));
      expect(draft.placeEvidence?.source, PlaceSource.upload,
          reason: 'the phone place it lost to is kept as evidence');
      expect(draft.homeSource, HomeSource.pin);
    });

    test('keeping the phone place vouches for it: PINNED', () async {
      phone.place = ScanPlace(
          lat: _lajpat.lat, lon: _lajpat.lon, accuracyMetres: 300, fromPhone: true);
      wizard().setShots([gallery(1, _havelock), gallery(2, _havelock)]);
      wizard().openDetails();
      await pumpEventQueue();
      wizard().answerConflict(pickQuestion: false);
      expect(state().placeSource, PlaceSource.pinned);
      expect(state().toDraft().placeEvidence?.source, PlaceSource.photo);
    });

    test('a typed place far from the photos is asked about too', () async {
      wizard().setShots([gallery(1, _havelock), gallery(2, _havelock)]);
      await pumpEventQueue();
      expect(state().placeSource, PlaceSource.photo);
      wizard().setPlace(
          areaLabel: 'Lajpat Nagar',
          city: 'Delhi',
          cell: encodeGeohash(_lajpat.lat, _lajpat.lon, precision: 8),
          source: PlaceSource.typed);
      expect(state().placeSource, PlaceSource.conflict);
      expect(state().place!.source, PlaceSource.typed);
    });

    test('a place set by hand is not moved by photos added later', () async {
      wizard().setShots([camera(1)]);
      wizard().setPlace(
          areaLabel: 'Lajpat Nagar',
          city: 'Delhi',
          cell: encodeGeohash(_lajpat.lat, _lajpat.lon, precision: 8),
          source: PlaceSource.pinned);
      wizard().setShots([...state().shots, gallery(2, _havelock)]);
      await pumpEventQueue();
      expect(state().placeSource, PlaceSource.pinned);
      expect(state().areaLabel, 'Lajpat Nagar');
    });

    test('"Make key" moves a photo to the front with its frame', () {
      wizard().setShots([camera(1), camera(2), camera(3)]);
      const framed = KeyFrame(x: 0.1, y: 0.1, w: 0.5, h: 0.375);
      wizard().setFrame(2, framed);
      wizard().setKeyPhoto(2);
      expect(state().bodyPhotos.first, _fakePhoto(3));
      expect(state().setFrameOf(0), framed);
      expect(state().toDraft().keyFrame, framed);
    });
  });

  // The duplicate Fofo (Vortex, build 481): Add dog is a shell tab, so the
  // wizard was never disposed; after registering, the form still held the dog
  // on its confirm step, and tapping Register again saved a second one.
  group('registering twice', () {
    late ProviderContainer container;
    late _FakeDogRepository repo;
    late FakeConfirmationRepository confirmations;

    setUp(() async {
      repo = _FakeDogRepository();
      confirmations = FakeConfirmationRepository();
      container = ProviderContainer(overrides: [
        confirmationRepositoryProvider.overrideWithValue(confirmations),
        aiClientProvider.overrideWithValue(_offlineAiClient()),
        authRepositoryProvider.overrideWithValue(FakeAuthRepository(
            initialUser: const AppUser(uid: 'me', displayName: 'Me'))),
        dogRepositoryProvider.overrideWithValue(repo),
        userRepositoryProvider.overrideWithValue(_NoopUserRepository()),
        locationServiceProvider.overrideWithValue(const _NoLocation()),
      ]);
      // The kept-alive tab: something always listens to the wizard.
      container.listen(registerWizardProvider, (prev, next) {});
      container.listen(authControllerProvider, (prev, next) {});
      await container.read(authControllerProvider.future);
    });
    tearDown(() => container.dispose());

    WizardState fofo() {
      container.read(registerWizardProvider.notifier)
        ..addBodyPhoto(_fakePhoto())
        ..addBodyPhoto(_fakePhoto(1))
        ..setName('Fofo')
        ..setKind(DogKind.pet)
        ..setPlace(
            areaLabel: 'Indiranagar',
            city: 'Bengaluru',
            cell: 'tdr1v9qp',
            source: PlaceSource.typed);
      return container.read(registerWizardProvider);
    }

    test('a registered draft is cleared even though the tab keeps it alive',
        () async {
      final before = fofo();
      expect(before.canAdd, isTrue);
      await container
          .read(registerControllerProvider.notifier)
          .submit(before.toDraft());

      final after = container.read(registerWizardProvider);
      expect(after.name, '');
      expect(after.bodyPhotos, isEmpty);
      expect(after.draftId, isNot(before.draftId));
    });

    test('a scan that was none of them starts the form and is linked once',
        () async {
      final photo = _fakePhoto(3);
      container.read(addDogPrefillProvider.notifier).set(AddDogPrefill(
        photo: photo,
        cell: 'tdr1v9qp',
        source: HomeSource.here,
        scanId: 'scan1',
      ));
      final started = container.read(registerWizardProvider);
      expect(started.bodyPhotos.single, same(photo));
      expect(started.homeCell, 'tdr1v9qp');
      expect(started.placeSource, PlaceSource.here,
          reason: "the scan's own fix is here now");

      container.read(registerWizardProvider.notifier)
        ..addBodyPhoto(_fakePhoto(4))
        ..setName('Fofo');
      final id = await container
          .read(registerControllerProvider.notifier)
          .submit(container.read(registerWizardProvider).toDraft());
      expect(confirmations.linked, [('scan1', id)]);
      expect(container.read(addDogPrefillProvider), isNull);
      expect(container.read(registerWizardProvider).bodyPhotos, isEmpty);

      // The next dog has nothing to do with that scan.
      await container
          .read(registerControllerProvider.notifier)
          .submit(fofo().toDraft());
      expect(confirmations.linked, hasLength(1));
    });

    test('a scan belongs to the person who made it', () async {
      final auth = container.read(authControllerProvider.notifier);
      container.read(addDogPrefillProvider.notifier).set(AddDogPrefill(
        photo: _fakePhoto(3),
        cell: 'tdr1v9qp',
        source: HomeSource.here,
        scanId: 'scan1',
      ));
      await auth.signOut();
      expect(container.read(addDogPrefillProvider), isNull);
      expect(container.read(registerWizardProvider).bodyPhotos, isEmpty);
      expect(container.read(registerWizardProvider).homeCell, isNull);
    });

    test('the same scan again still starts a fresh form', () async {
      final photo = _fakePhoto(3);
      AddDogPrefill prefill() => AddDogPrefill(photo: photo, scanId: 'scan1');
      container.read(addDogPrefillProvider.notifier).set(prefill());
      container.read(registerWizardProvider.notifier).setName('Fofo');
      expect(container.read(registerWizardProvider).name, 'Fofo');
      container.read(addDogPrefillProvider.notifier).set(prefill());
      final again = container.read(registerWizardProvider);
      expect(again.name, '');
      expect(again.bodyPhotos.single, same(photo));
    });

    test('a scan whose photo was taken out of the form is not linked',
        () async {
      container.read(addDogPrefillProvider.notifier).set(AddDogPrefill(
        photo: _fakePhoto(3),
        cell: null,
        source: null,
        scanId: 'scan1',
      ));
      container.read(registerWizardProvider.notifier).removeBodyPhoto(0);
      await container
          .read(registerControllerProvider.notifier)
          .submit(fofo().toDraft());
      expect(confirmations.linked, isEmpty);
    });

    test('the same draft saved twice is one dog', () async {
      final draft = fofo().toDraft();
      final register = container.read(registerControllerProvider.notifier);
      final first = await register.submit(draft);
      final second = await register.submit(draft);
      expect(second, first);
      expect(repo.registered, hasLength(1));
    });

    test('a second submit while the first runs is refused', () async {
      final draft = fofo().toDraft();
      final register = container.read(registerControllerProvider.notifier);
      final first = register.submit(draft);
      await expectLater(
          register.submit(draft), throwsA(isA<RegisterInProgress>()));
      await first;
      expect(repo.registered, hasLength(1));
    });
  });

  // Vortex, 2026-12-05: "it should start uploading as soon as I upload the
  // image... It shouldn't wait till I hit register" (ADR-0045).
  group('early upload', () {
    late ProviderContainer container;
    late _UploadingDogRepository repo;

    setUp(() async {
      repo = _UploadingDogRepository();
      container = ProviderContainer(overrides: [
        confirmationRepositoryProvider
            .overrideWithValue(FakeConfirmationRepository()),
        aiClientProvider.overrideWithValue(_offlineAiClient()),
        authRepositoryProvider.overrideWithValue(FakeAuthRepository(
            initialUser: const AppUser(uid: 'me', displayName: 'Me'))),
        dogRepositoryProvider.overrideWithValue(repo),
        userRepositoryProvider.overrideWithValue(_NoopUserRepository()),
        locationServiceProvider.overrideWithValue(const _NoLocation()),
      ]);
      container.listen(registerWizardProvider, (prev, next) {});
      container.listen(authControllerProvider, (prev, next) {});
      await container.read(authControllerProvider.future);
    });
    tearDown(() => container.dispose());

    RegisterWizardController wizard() =>
        container.read(registerWizardProvider.notifier);

    Future<void> idle() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    DogDraft fofo() {
      wizard()
        ..setName('Fofo')
        ..setKind(DogKind.pet)
        ..setPlace(
            areaLabel: 'Indiranagar',
            city: 'Bengaluru',
            cell: 'tdr1v9qp',
            source: PlaceSource.typed);
      return container.read(registerWizardProvider).toDraft();
    }

    test('a photo is sent when picked, and Register only publishes it',
        () async {
      wizard().addBodyPhoto(_fakePhoto());
      final id = container.read(registerWizardProvider).draftId;
      await idle();
      expect(repo.sent, ['$id/draft-1']);
      await container.read(registerControllerProvider.notifier).submit(fofo());
      expect(repo.registered.single.uploadedPhotoIds, ['draft-1']);
      expect(repo.sent, hasLength(1));
      expect(repo.deleted, isEmpty);
    });

    test('Register waits only for the photo still on its way', () async {
      repo.hold = Completer<void>();
      wizard().addBodyPhoto(_fakePhoto());
      final saving =
          container.read(registerControllerProvider.notifier).submit(fofo());
      await idle();
      expect(repo.registered, isEmpty);
      repo.hold!.complete();
      await saving;
      expect(repo.registered.single.uploadedPhotoIds, ['draft-1']);
    });

    test('removing a photo deletes what was sent', () async {
      wizard()
        ..addBodyPhoto(_fakePhoto(1))
        ..addBodyPhoto(_fakePhoto(2));
      final id = container.read(registerWizardProvider).draftId;
      await idle();
      wizard().removeBodyPhoto(0);
      await idle();
      expect(repo.deleted, ['$id/draft-1']);
      await container.read(registerControllerProvider.notifier).submit(fofo());
      expect(repo.registered.single.uploadedPhotoIds, ['draft-2']);
    });

    test('a removed photo whose delete failed offline never shows on the '
        'profile: Register deletes it', () async {
      repo.loseDeletes = true;
      wizard()
        ..addBodyPhoto(_fakePhoto(1))
        ..addBodyPhoto(_fakePhoto(2));
      final id = container.read(registerWizardProvider).draftId;
      await idle();
      wizard().removeBodyPhoto(0);
      await idle();
      expect(repo.deleted, isEmpty);
      expect(repo.photoDocs.keys, contains('$id/draft-1'));
      await container.read(registerControllerProvider.notifier).submit(fofo());
      final draft = repo.registered.single;
      expect(draft.uploadedPhotoIds, ['draft-2']);
      expect(draft.strayDraftIds, ['draft-1']);
      expect(repo.photoDocs.keys, ['$id/draft-2']);
      expect(repo.profilePhotos(id), ['draft-2']);
    });

    test('a draft left under a registered dog is never one of its photos',
        () {
      expect(isDogPhoto({'type': 'body', 'draft': true}), isFalse);
      expect(isDogPhoto({'type': 'body'}), isTrue);
      expect(isDogPhoto({'type': 'body', 'draft': false}), isTrue);
    });

    test('leaving the wizard without registering deletes its photos',
        () async {
      wizard().addBodyPhoto(_fakePhoto());
      final id = container.read(registerWizardProvider).draftId;
      await idle();
      container.invalidate(registerWizardProvider); // the Add dog tab reset
      container.read(registerWizardProvider);
      await idle();
      expect(repo.deleted, ['$id/draft-1']);
    });

    test('a registered dog keeps its photos when the form is cleared',
        () async {
      wizard().addBodyPhoto(_fakePhoto());
      await idle();
      await container.read(registerControllerProvider.notifier).submit(fofo());
      await idle();
      expect(container.read(registerWizardProvider).bodyPhotos, isEmpty);
      expect(repo.deleted, isEmpty);
    });

    test('a Register retry sends no photo and no dog twice', () async {
      repo.failFirstRegister = true;
      wizard().addBodyPhoto(_fakePhoto());
      await idle();
      final draft = fofo();
      final register = container.read(registerControllerProvider.notifier);
      await expectLater(register.submit(draft), throwsA(anything));
      await register.submit(draft);
      expect(repo.sent, hasLength(1));
      expect(repo.registered, hasLength(1));
      expect(repo.registered.single.uploadedPhotoIds, ['draft-1']);
      expect(repo.deleted, isEmpty);
    });
  });

  group('wizard flow (widget)', () {
    Widget app(DogRepository dogs,
        {MapLocation? where,
        Stream<Uint8List> Function(int)? gallery,
        DogVision? vision}) {
      return ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(
            FakeAuthRepository(
              initialUser:
                  const AppUser(uid: 'me', displayName: 'Sunny Neighbour'),
            ),
          ),
          dogRepositoryProvider.overrideWithValue(dogs),
          dogVisionProvider.overrideWithValue(vision ?? FakeDogVision()),
          userRepositoryProvider.overrideWithValue(_NoopUserRepository()),
          // No platform camera in tests: "capture" returns a fixture JPEG.
          imageCaptureProvider
              .overrideWithValue((ImageSource source) async => _fakePhoto()),
          if (gallery != null) galleryPickProvider.overrideWithValue(gallery),
          // No platform GPS either. Standing in with "no location available"
          // also pins the contract that matters most: registration must
          // complete normally when location is unavailable or refused.
          locationServiceProvider.overrideWithValue(const _NoLocation()),
          mapLocationProvider.overrideWithValue(where ?? _PinHere()),
          areaGeocoderProvider.overrideWithValue(const _Geocoder()),
          pickerMapBuilderProvider.overrideWithValue(
              (props) => const SizedBox(height: 200)),
        ],
        // The real app's router watches auth state before any screen builds;
        // stand in for that here so the submit's "who am I" read is resolved.
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, child) {
              ref.watch(authControllerProvider);
              return child!;
            },
            child: const RegisterScreen(),
          ),
        ),
      );
    }

    /// Types where the dog lives and waits out the lookup's pause.
    Future<void> livesIn(WidgetTester tester) async {
      await tester.enterText(find.byKey(const Key('picker-area')), 'Indiranagar');
      await tester.enterText(find.byKey(const Key('picker-city')), 'Bengaluru');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    Future<void> pump(WidgetTester tester, Widget w) async {
      tester.view.physicalSize = const Size(810, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(w);
      await tester.pumpAndSettle();
    }

    testWidgets('full happy path: photos → details → confirm → done',
        (tester) async {
      final repo = _FakeDogRepository();
      final where = _PinHere();
      await pump(tester, app(repo, where: where));

      // S-07a: Next is gated until a photo is added.
      final next = find.widgetWithText(FilledButton, 'Next');
      expect(tester.widget<FilledButton>(next).onPressed, isNull);
      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();

      // No nose step any more (ADR-0022): straight to details.
      expect(find.textContaining('nose'), findsNothing);

      // S-07c: name + a temperament tag.
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Name *'), 'Laddu');
      await tester.tap(find.text('Friendly'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(next).onPressed, isNull,
          reason: 'street dog or pet is required');
      await tester.tap(find.text('Street dog'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(next).onPressed, isNull,
          reason: 'where the dog lives is required');
      await livesIn(tester);
      // Round 7: the map switch is its own card on this step.
      final mapSwitch = find.byKey(const Key('register-map-switch'));
      await tester.ensureVisible(mapSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(mapSwitch).value, isTrue,
          reason: 'a street dog goes on the map by default');
      await tester.tap(next);
      await tester.pumpAndSettle();

      // S-07d: everything captured is on the summary.
      expect(find.text('Indiranagar, Bengaluru'), findsOneWidget);
      expect(find.text('Laddu'), findsOneWidget);
      expect(find.text('Shown'), findsOneWidget); // On the map
      expect(find.textContaining('Nose print'), findsNothing);
      // Two quick taps in one frame register one dog.
      await tester.tap(find.text('Register'));
      await tester.tap(find.text('Register'), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(repo.registered, hasLength(1));
      // And the form is empty again for the next dog.
      expect(find.text('Camera'), findsOneWidget);
      expect(find.text('Laddu'), findsNothing);
      expect(find.text('Register'), findsNothing);
      final draft = repo.registered.single;
      expect(draft.details.name, 'Laddu');
      expect(draft.details.temperamentTags, ['friendly']);
      expect(draft.bodyPhotos, hasLength(1));
      expect(draft.details.kind, DogKind.street);
      expect(draft.pinCell, _streetCell);
      expect(draft.geohash, _streetCell.substring(0, 5));
      expect(draft.details.city, 'Bengaluru');
      expect(draft.homeSource, 'area');
      expect(where.asked, isEmpty,
          reason: 'the phone’s position is never the dog’s home by default');
    });

    testWidgets('a pet stays off the map unless the warning is accepted',
        (tester) async {
      final repo = _FakeDogRepository();
      final where = _PinHere();
      await pump(tester, app(repo, where: where));

      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      final next = find.widgetWithText(FilledButton, 'Next');
      await tester.tap(next);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Name *'), 'Bruno');
      await tester.tap(find.text('Pet'));
      await tester.pumpAndSettle();
      await livesIn(tester);
      final mapSwitch = find.byKey(const Key('register-map-switch'));
      await tester.ensureVisible(mapSwitch);
      await tester.pumpAndSettle();

      bool on() => tester.widget<Switch>(mapSwitch).value;
      expect(on(), isFalse, reason: 'a pet is off by default');

      await tester.tap(mapSwitch);
      await tester.pumpAndSettle();
      expect(find.text('Put your pet on the map?'), findsOneWidget);
      await tester.tap(find.text('Keep it off'));
      await tester.pumpAndSettle();
      expect(on(), isFalse);

      await tester.tap(mapSwitch);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show the area'));
      await tester.pumpAndSettle();
      expect(on(), isTrue);

      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text('Shown'), findsOneWidget); // On the map
      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();
      final draft = repo.registered.single;
      expect(draft.details.kind, DogKind.pet);
      expect(draft.pinCell, _streetCell,
          reason: 'a pet pin is the spot picked too (ADR-0033)');
    });

    testWidgets('a pet left off the map never asks for a location',
        (tester) async {
      final repo = _FakeDogRepository();
      final where = _PinHere();
      await pump(tester, app(repo, where: where));

      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      final next = find.widgetWithText(FilledButton, 'Next');
      await tester.tap(next);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Name *'), 'Bruno');
      await tester.tap(find.text('Pet'));
      await tester.pumpAndSettle();
      await livesIn(tester);
      await tester.tap(next);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();

      expect(repo.registered.single.pinCell, isNull);
      expect(where.asked, isEmpty);
    });

    testWidgets('the library adds several photos at once, up to the cap',
        (tester) async {
      final asked = <int>[];
      Stream<Uint8List> pickFive(int limit) async* {
        asked.add(limit);
        // The picker is told the room left, but never trusted to keep to it.
        for (var i = 0; i < 5; i++) {
          yield _fakePhoto(i + 1);
        }
      }

      await pump(tester, app(_FakeDogRepository(), gallery: pickFive));
      int count() => ProviderScope.containerOf(
              tester.element(find.byType(RegisterScreen)))
          .read(registerWizardProvider)
          .bodyPhotos
          .length;

      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gallery'));
      await tester.pumpAndSettle();

      expect(asked, [WizardState.maxBodyPhotos - 1]);
      expect(count(), WizardState.maxBodyPhotos);
      // Full: no more add buttons.
      expect(find.text('Gallery'), findsNothing);
    });

    Future<void> toConfirm(WidgetTester tester, String name,
        {Future<void> Function()? onPhotos}) async {
      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gallery'));
      await tester.pumpAndSettle();
      if (onPhotos != null) await onPhotos();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Name *'), name);
      await tester.tap(find.text('Street dog'));
      await tester.pumpAndSettle();
      await livesIn(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
    }

    Stream<Uint8List> pickTwo(int limit) async* {
      yield _fakePhoto(7);
      yield _fakePhoto(8);
    }

    testWidgets('each photo shows its own progress as the server confirms it',
        (tester) async {
      final repo = _FakeDogRepository();
      final gates = [for (var i = 0; i < 3; i++) Completer<void>()];
      repo.photoGate = (n) => gates[n - 1].future;
      await pump(tester,
          app(repo, where: _PinHere(), gallery: pickTwo));
      await toConfirm(tester, 'Fofo');

      await tester.tap(find.text('Register'));
      await tester.pump();
      expect(find.bySemanticsLabel('Photo 1, saving'), findsOneWidget);
      expect(find.bySemanticsLabel('Photo 2, waiting'), findsOneWidget);
      expect(find.bySemanticsLabel('Photo 3, waiting'), findsOneWidget);
      expect(find.text('PHOTOS SAVED  0 / 3'), findsOneWidget);

      gates[0].complete();
      await tester.pump();
      expect(find.bySemanticsLabel('Photo 1, saved'), findsOneWidget);
      expect(find.bySemanticsLabel('Photo 2, saving'), findsOneWidget);
      expect(find.text('PHOTOS SAVED  1 / 3'), findsOneWidget);

      gates[1].complete();
      gates[2].complete();
      await tester.pumpAndSettle();
      expect(repo.registered, hasLength(1));
      expect(find.textContaining('Fofo is registered. Thank you!'),
          findsOneWidget);
    });

    testWidgets('Reduce Motion: the saving line stands still', (tester) async {
      final repo = _FakeDogRepository();
      final gate = Completer<void>();
      repo.photoGate = (n) => gate.future;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await pump(tester, app(repo, where: _PinHere(), gallery: pickTwo));
      await toConfirm(tester, 'Fofo');
      await tester.tap(find.text('Register'));
      await tester.pump();
      expect(find.bySemanticsLabel('Photo 1, saving'), findsOneWidget);
      expect(find.byKey(const ValueKey('filing-line-still')), findsNWidgets(3));
      expect(find.byKey(const ValueKey('filing-line-running')), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('a photo that did not save is reported, not hidden',
        (tester) async {
      final repo = _FakeDogRepository()..savedOnly = 1;
      await pump(tester, app(repo, where: _PinHere(), gallery: pickTwo));
      await toConfirm(tester, 'Fofo');
      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();
      expect(repo.registered, hasLength(1));
      expect(find.textContaining('only 1 of 3 photos were saved'),
          findsOneWidget);
    });

    testWidgets('"Make key" makes a photo the key photo, saved first',
        (tester) async {
      final repo = _FakeDogRepository();
      await pump(tester, app(repo, where: _PinHere(), gallery: pickTwo));
      await toConfirm(tester, 'Fofo', onPhotos: () async {
        expect(find.text('KEY'), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('Make photo 3 the key photo'));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel(RegExp(r'^Photo 3, key photo')),
            findsOneWidget);
      });
      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();

      final draft = repo.registered.single;
      expect(draft.bodyPhotos.first, _fakePhoto(8));
      expect(draft.bodyPhotos, hasLength(3));
      // An 8 px square photo: the widest 4:3 frame, centred.
      expect(draft.keyFrame,
          const KeyFrame(x: 0, y: 0.125, w: 1, h: 0.75));
    });

    testWidgets('tapping any photo frames it, and the key photo stays',
        (tester) async {
      final repo = _FakeDogRepository();
      await pump(tester, app(repo, where: _PinHere(), gallery: pickTwo));
      await toConfirm(tester, 'Fofo', onPhotos: () async {
        await tester.tap(find.bySemanticsLabel(RegExp(r'^Photo 2')));
        await tester.pumpAndSettle();
        expect(find.text('Frame the photo'), findsOneWidget);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel(RegExp(r'^Photo 1, key photo')),
            findsOneWidget);
      });
      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();

      // Every photo is saved with its frame, key photo first.
      final draft = repo.registered.single;
      expect(draft.photoFrames, hasLength(3));
      expect(draft.photoFrames, everyElement(isNotNull));
      expect(draft.photoFrames.first, draft.keyFrame);
    });

    testWidgets('tapping Add dog again starts over; other tabs leave it',
        (tester) async {
      await pump(tester, app(_FakeDogRepository()));
      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp(r'^Photo 1')), findsOneWidget);

      final resets = ProviderScope.containerOf(
              tester.element(find.byType(RegisterScreen)))
          .read(tabResetProvider.notifier);
      resets.reset(ShellTab.scan);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp(r'^Photo 1')), findsOneWidget);

      resets.reset(ShellTab.addDog);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp(r'^Photo 1')), findsNothing);
    });

    testWidgets('a photo the phone thinks shows no dog is flagged, and kept',
        (tester) async {
      final repo = _FakeDogRepository();
      await pump(
          tester,
          app(repo,
              where: _PinHere(),
              gallery: pickTwo,
              vision: FakeDogVision(
                  const DogCheck(verdict: DogVerdict.noDog))));
      await toConfirm(tester, 'Fofo', onPhotos: () async {
        expect(find.text('NO DOG?'), findsNWidgets(3));
        expect(find.textContaining('may not show the dog clearly'),
            findsOneWidget);
      });
      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();
      expect(repo.registered.single.bodyPhotos, hasLength(3));
    });

    testWidgets('a failed submit keeps the draft (AC6)',
        (tester) async {
      final repo = _FakeDogRepository(failFirstRegister: true);
      await pump(tester, app(repo));

      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Name *'), 'Laddu');
      await tester.tap(find.text('Street dog'));
      await tester.pumpAndSettle();
      await livesIn(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      // First submit fails (offline): designed failure state, draft intact.
      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();
      expect(find.textContaining('still here'), findsOneWidget);
      expect(find.text('Laddu'), findsOneWidget);
      expect(repo.registered, isEmpty, reason: 'atomic: nothing partial');

      // Retry succeeds with the same draft.
      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();
      expect(repo.registered, hasLength(1));
    });
  });

  group('key photo', () {
    late ProviderContainer container;
    late FakeDogVision vision;
    setUp(() {
      vision = FakeDogVision();
      container = ProviderContainer(
          overrides: [dogVisionProvider.overrideWithValue(vision)]);
      container.listen(registerWizardProvider, (prev, next) {});
    });
    tearDown(() => container.dispose());

    RegisterWizardController wizard() =>
        container.read(registerWizardProvider.notifier);
    WizardState state() => container.read(registerWizardProvider);

    test('the frame starts on the face the phone found', () async {
      vision.result = const DogCheck(
        verdict: DogVerdict.dog,
        box: DogBox(x: 0, y: 0, w: 1, h: 1, confidence: 0.9),
        face: FacePoint(x: 0.5, y: 0.9, source: FacePointSource.nose),
      );
      wizard().addBodyPhoto(_fakePhoto(1));
      await Future<void>.delayed(Duration.zero);
      expect(state().checkOf(0)?.verdict, DogVerdict.dog);
      // A 4:3 frame on a square photo can only slide down to the bottom.
      expect(state().effectiveKeyFrame,
          const KeyFrame(x: 0, y: 0.25, w: 1, h: 0.75));
    });

    test('removing photos keeps the key photo and its frame', () {
      for (var i = 0; i < 3; i++) {
        wizard().addBodyPhoto(_fakePhoto(i));
      }
      wizard().setKeyPhoto(2);
      expect(state().bodyPhotos, [_fakePhoto(2), _fakePhoto(0), _fakePhoto(1)]);
      const framed = KeyFrame(x: 0.1, y: 0.1, w: 0.5, h: 0.375);
      wizard().setFrame(0, framed);
      wizard().removeBodyPhoto(1);
      expect(state().setFrameOf(0), framed);
      expect(state().toDraft().bodyPhotos.first, _fakePhoto(2));
      expect(state().toDraft().keyFrame, framed);

      // Removing the key photo itself makes the next one the key, unframed.
      wizard().removeBodyPhoto(0);
      expect(state().bodyPhotos, [_fakePhoto(1)]);
      expect(state().setFrameOf(0), isNull);
      expect(state().frames, hasLength(1));
      expect(state().photoChecks, hasLength(1));
    });

    test('choosing another key photo keeps every frame', () {
      wizard().addBodyPhoto(_fakePhoto(1));
      wizard().addBodyPhoto(_fakePhoto(2));
      const framed = KeyFrame(x: 0, y: 0, w: 0.5, h: 0.375);
      wizard().setFrame(0, framed);
      wizard().setKeyPhoto(1);
      expect(state().setFrameOf(1), framed);
      final draft = state().toDraft();
      expect(draft.bodyPhotos, [_fakePhoto(2), _fakePhoto(1)]);
      // Frames follow their photos.
      expect(draft.photoFrames[1], framed);
      expect(draft.keyFrame, draft.photoFrames[0]);
    });

    test('the Add dog tab reset empties the wizard', () {
      wizard().addBodyPhoto(_fakePhoto(1));
      wizard().setName('Laddu');
      container.invalidate(registerWizardProvider);
      expect(state().bodyPhotos, isEmpty);
      expect(state().name, isEmpty);
    });
  });

  // Android can stop the app while the camera is open (low-RAM phones);
  // image_picker hands the photo back on the next start.
  group('a camera photo Android took away', () {
    ProviderContainer containerWith(Future<Uint8List?> Function() reader) {
      final c = ProviderContainer(overrides: [
        aiClientProvider.overrideWithValue(_offlineAiClient()),
        lostPhotoReaderProvider.overrideWithValue(reader),
      ]);
      addTearDown(c.dispose);
      return c;
    }

    test('comes back before the wizard opens: the wizard starts with it',
        () async {
      final photo = _fakePhoto(3);
      final c = containerWith(() async => photo);
      c.listen(lostPhotoProvider, (_, _) {});
      await pumpEventQueue();
      expect(c.read(lostPhotoProvider), same(photo));

      c.listen(registerWizardProvider, (_, _) {});
      await pumpEventQueue();
      expect(c.read(registerWizardProvider).bodyPhotos, [same(photo)]);
      expect(c.read(lostPhotoProvider), isNull, reason: 'taken once');
    });

    test('comes back while the wizard is open: it is added', () async {
      final photo = _fakePhoto(4);
      final arrives = Completer<Uint8List?>();
      final c = containerWith(() => arrives.future);
      c.listen(registerWizardProvider, (_, _) {});
      expect(c.read(registerWizardProvider).bodyPhotos, isEmpty);

      arrives.complete(photo);
      await pumpEventQueue();
      expect(c.read(registerWizardProvider).bodyPhotos, [same(photo)]);
    });

    test('nothing to recover: the wizard starts empty', () async {
      final c = containerWith(() async => null);
      c.listen(registerWizardProvider, (_, _) {});
      await pumpEventQueue();
      expect(c.read(registerWizardProvider).bodyPhotos, isEmpty);
    });
  });
}
