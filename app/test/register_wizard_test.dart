import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/camera/camera_shot.dart';
import 'package:pawid/core/camera/dog_album_page.dart';
import 'package:pawid/core/camera/dog_library.dart';
import 'package:pawid/core/camera/snout_camera.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/core/images/dog_vision.dart';
import 'package:pawid/core/images/key_frame.dart';
import 'package:pawid/core/images/lost_photo.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/widgets/notebook/pencil.dart';
import 'package:pawid/core/location/location_service.dart';
import 'package:pawid/core/location/place_trust.dart';
import 'package:pawid/core/location/scan_place.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/board/board_repository.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/dogs/draft_photos.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/data/supabase/refusal.dart';
import 'package:pawid/features/map/data/area_geocoder.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/data/pin_cache.dart';
import 'package:pawid/features/map/data/place_namer.dart';
import 'package:pawid/features/map/presentation/location_picker.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart'
    show dogByIdProvider;
import 'package:pawid/features/register/application/register_controller.dart';
import 'package:pawid/features/register/application/register_wizard_controller.dart';
import 'package:pawid/features/register/presentation/register_screen.dart';

import 'fakes/dead_buttons.dart';
import 'fakes/fake_board_repository.dart';
import 'fakes/fake_confirmation_repository.dart';
import 'fakes/bad_names.dart';
import 'fakes/small_phone.dart';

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
      ? (spot: 'Havelock Island', district: 'Port Blair', city: '')
      : (spot: 'Lajpat Nagar', district: 'South Delhi', city: 'Delhi');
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
  Future<bool> dogExists(String dogId) async => dogs.containsKey(dogId);
}

class _NoLocation implements LocationService {
  const _NoLocation();

  @override
  Future<ScanPlace?> currentPlace() async => null;
}

class _FakeDogRepository implements DogRepository {
  /// The first Register fails as if offline (AC6).
  bool failFirstRegister = false;

  /// What the next registerDog throws, once (a refusal from the server).
  Object? registerFailsWith;

  /// The next registerDog saves the dog, but throws this instead of an answer.
  Object? loseAnswerAs;

  /// The next registerDog gets no answer either, and saves the dog only when
  /// the one after it arrives.
  bool landLate = false;
  DogDraft? _late;

  /// What the next updateDetails throws, once.
  Object? updateFailsWith;

  /// The next updateDetails saves, but its answer is lost.
  bool updateLosesAnswer = false;

  /// What updateDetails was given.
  final updates = <(DogDetails, HomePlace?)>[];
  final List<DogDraft> registered = [];

  /// Photos after this many are "lost" (a later write failed).
  int? savedOnly;

  /// Awaited before photo `n` (1-based) is reported saved.
  Future<void> Function(int n)? photoGate;

  @override
  Stream<List<Dog>> watchDogs() => Stream.value(const []);

  @override
  Stream<List<Dog>> watchMyDogs(String uid) => Stream.value(const []);

  @override
  Future<String> registerDog(
    DogDraft draft, {
    required String registeredBy,
    PhotoSaved? onPhotoSaved,
  }) async {
    final failWith = registerFailsWith;
    if (failWith != null) {
      registerFailsWith = null;
      throw failWith;
    }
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
    if (landLate) {
      landLate = false;
      _late = draft;
      throw TimeoutException('no answer');
    }
    if (_late case final late?) {
      _land(late, late.dogId!);
      _late = null;
    }
    final id = draft.dogId ?? 'new-id-${registered.length}';
    _land(draft, id);
    final lost = loseAnswerAs;
    loseAnswerAs = null;
    if (lost != null) throw lost;
    if (dropsAfterRegister) unreadable = pins!.unreadable = true;
    return id;
  }

  /// The dogs on the server, and their pins.
  final dogs = <String, Dog>{};
  _FakePins? pins;

  /// Like register_dog: a dog that is there already stays as it is.
  void _land(DogDraft draft, String id) {
    if (dogs.containsKey(id)) return;
    registered.add(draft);
    dogs[id] = _dogOf(id, draft.details, draft.geohash, draft.placeSource);
    if (draft.pinCell case final cell?) pins?.cells[id] = cell;
  }

  static Dog _dogOf(
          String id, DogDetails d, String? geohash, PlaceSource? source) =>
      Dog(
        id: id,
        name: d.name,
        status: 'active',
        sex: d.sex,
        ageBand: d.ageBand,
        earNotch: d.earNotch,
        collar: d.collar,
        temperamentTags: d.temperamentTags,
        notes: d.notes,
        breedLabel: d.breedLabel,
        areaLabel: d.areaLabel,
        city: d.city,
        kind: d.kind,
        approxGeohash: geohash,
        placeSource: source,
        registeredBy: 'me',
      );

  @override
  Future<Dog?> getDog(String id) async {
    await held?.future;
    return unreadable ? throw Exception('offline') : dogs[id];
  }

  /// While set, reading a dog waits for it.
  Completer<void>? held;

  /// The connection drops once a dog is saved and its answer is here.
  bool dropsAfterRegister = false;
  bool unreadable = false;

  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) => Stream.value(const []);

  @override
  Future<void> updateDetails(String dogId, DogDetails details,
      {HomePlace? place}) async {
    final failWith = updateFailsWith;
    updateFailsWith = null;
    if (failWith != null) throw failWith;
    updates.add((details, place));
    final old = dogs[dogId];
    if (old == null) return;
    // As on the server: a new kind takes the pin away, a new place moves it.
    if (details.kind != old.kind) pins?.cells.remove(dogId);
    if (place != null && (pins?.cells.containsKey(dogId) ?? false)) {
      pins!.cells[dogId] = place.cell;
    }
    dogs[dogId] = _dogOf(dogId, details, place?.geohash ?? old.approxGeohash,
        place?.trust ?? old.placeSource);
    if (updateLosesAnswer) {
      updateLosesAnswer = false;
      throw TimeoutException('no answer');
    }
  }

  @override
  Future<void> fixHome(String dogId, HomePlace? place,
      {String? areaLabel, String? city}) async {}

  @override
  Future<int> addBodyPhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy, List<String>? photoIds}) async => 0;
  @override
  Future<void> deletePhoto(String dogId, String photoId) async {}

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

/// The map pins on the server. [offline]: none can be put down or taken off
/// (the check of its picture is down).
class _FakePins implements MapPinRepository {
  final cells = <String, String>{};
  int writes = 0;
  bool offline = false;
  bool unreadable = false;

  /// The live channel behind a pin never answers that it is closed.
  bool neverCloses = false;

  @override
  Stream<MapPin?> watchPin(String dogId) {
    if (unreadable) return Stream.error(Exception('offline'));
    final cell = cells[dogId];
    final pin = cell == null
        ? null
        : MapPin(
            dogId: dogId,
            cell: cell,
            kind: DogKind.street,
            name: 'Fofo',
            seenAt: DateTime.now());
    if (!neverCloses) return Stream.value(pin);
    return Stream.multi((out) => out
      ..onCancel = (() => Completer<void>().future)
      ..add(pin));
  }

  @override
  Future<void> place(Dog dog, HomePlace place,
      {String? areaLabel, String? city}) async {
    if (offline) throw Exception('offline');
    writes++;
    cells[dog.id] = place.cell;
  }

  @override
  Future<void> remove(String dogId) async {
    if (offline) throw Exception('offline');
    writes++;
    cells.remove(dogId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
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

/// Add dog's first page in tests: the real album, and a stand-in camera with
/// a shutter (adds a fixture photo), Next and Cancel.
Widget _testOpener({
  required bool camera,
  required List<CameraShot> initial,
  required ValueChanged<List<CameraShot>> onNext,
  required VoidCallback onCancel,
  required ValueChanged<List<CameraShot>> onChanged,
  Key? key,
}) =>
    camera
        ? _FakeCamera(
            key: key,
            initial: initial,
            onNext: onNext,
            onCancel: onCancel,
            onChanged: onChanged)
        : DogAlbumPage(
            key: key,
            initial: initial,
            onNext: onNext,
            onCancel: onCancel,
            onChanged: onChanged);

class _FakeCamera extends StatefulWidget {
  const _FakeCamera({
    super.key,
    required this.initial,
    required this.onNext,
    required this.onCancel,
    required this.onChanged,
  });

  final List<CameraShot> initial;
  final ValueChanged<List<CameraShot>> onNext;
  final VoidCallback onCancel;
  final ValueChanged<List<CameraShot>> onChanged;

  @override
  State<_FakeCamera> createState() => _FakeCameraState();
}

class _FakeCameraState extends State<_FakeCamera> {
  late final _shots = [...widget.initial];

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          Text('shots: ${_shots.length}'),
          TextButton(
            key: const Key('fake-shutter'),
            onPressed: () {
              setState(() => _shots.add(CameraShot(
                  bytes: _fakePhoto(_shots.length + 5),
                  source: ShotSource.camera,
                  takenAt: DateTime.now())));
              widget.onChanged([..._shots]);
            },
            child: const Text('Shutter'),
          ),
          TextButton(
            key: const Key('fake-next'),
            onPressed: () => widget.onNext([..._shots]),
            child: const Text('Next'),
          ),
          TextButton(
            key: const Key('fake-cancel'),
            onPressed: widget.onCancel,
            child: const Text('Cancel'),
          ),
        ]),
      );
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

    // A scan of a photo from the library (a WhatsApp picture, say) with no
    // place in it, then "New dog": the phone is only where the person is now.
    test('a library photo carried over from a scan is not "here now" (sb49)',
        () async {
      phone.place = ScanPlace(
          lat: _lajpat.lat, lon: _lajpat.lon, accuracyMetres: 10, fromPhone: true);
      container
          .read(addDogPrefillProvider.notifier)
          .set(AddDogPrefill(photo: _fakePhoto(3)));
      wizard().openDetails();
      await pumpEventQueue();
      expect(state().placeSource, PlaceSource.upload);
    });

    test('a camera scan carried over is "here now" only while it is fresh (sb49)',
        () async {
      phone.place = ScanPlace(
          lat: _lajpat.lat, lon: _lajpat.lon, accuracyMetres: 10, fromPhone: true);
      for (final (age, source) in [
        (Duration.zero, PlaceSource.here),
        // Scanned in the street, "New dog" tapped at home.
        (const Duration(hours: 1), PlaceSource.upload),
      ]) {
        container.read(addDogPrefillProvider.notifier).set(AddDogPrefill(
            photo: _fakePhoto(3), takenAt: DateTime.now().subtract(age)));
        wizard().openDetails();
        await pumpEventQueue();
        expect(state().placeSource, source, reason: '$age');
      }
    });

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

    test('a pet is named by its district, a street dog by the spot (sb50)',
        () async {
      phone.place = ScanPlace(
          lat: _lajpat.lat, lon: _lajpat.lon, accuracyMetres: 30, fromPhone: true);
      wizard().setShots([camera(1), camera(2)]);
      wizard().openDetails();
      await pumpEventQueue();
      expect(state().areaLabel, 'Lajpat Nagar');
      wizard().setKind(DogKind.pet);
      expect(state().areaLabel, 'South Delhi');
      wizard().setKind(DogKind.street);
      expect(state().areaLabel, 'Lajpat Nagar');
      wizard().setShowOnMap(false);
      expect(state().areaLabel, 'South Delhi',
          reason: 'kept off the map, its words must not tell where it is');
      wizard().setShowOnMap(true);
      expect(state().areaLabel, 'Lajpat Nagar');
    });

    test('words a person wrote stay when the dog turns out to be a pet (sb50)',
        () async {
      wizard().setShots([camera(1)]);
      wizard().setPlace(
          areaLabel: 'Behind the tea stall',
          city: 'Delhi',
          cell: encodeGeohash(_lajpat.lat, _lajpat.lon, precision: 8),
          source: PlaceSource.pinned);
      wizard().setKind(DogKind.pet);
      expect(state().areaLabel, 'Behind the tea stall');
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
      expect(state().questionName?.spot, 'Havelock Island');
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
    late _FakePins pins;

    setUp(() async {
      repo = _FakeDogRepository();
      pins = repo.pins = _FakePins();
      confirmations = FakeConfirmationRepository();
      container = ProviderContainer(overrides: [
        confirmationRepositoryProvider.overrideWithValue(confirmations),
        aiClientProvider.overrideWithValue(_offlineAiClient()),
        authRepositoryProvider.overrideWithValue(FakeAuthRepository(
            initialUser: const AppUser(uid: 'me', displayName: 'Me'))),
        dogRepositoryProvider.overrideWithValue(repo),
        mapPinRepositoryProvider.overrideWithValue(pins),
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

    test('the map asks again for the area a new dog is in (sb49)', () async {
      final now = DateTime.now();
      final map = container.read(pinCacheProvider)..put('tdr1v', const [], now);
      expect(map.toLoad(['tdr1v'], now), isEmpty);
      await container
          .read(registerControllerProvider.notifier)
          .submit(fofo().toDraft());
      expect(map.toLoad(['tdr1v'], now), ['tdr1v']);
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

    // The dog was saved, only the answer was lost: Add says it couldn't, the
    // form is corrected, and Add is tapped again.
    group('changed after an Add that got no answer (sb49):', () {
      Future<void> addAgain() => container
          .read(registerControllerProvider.notifier)
          .submit(container.read(registerWizardProvider).toDraft());

      RegisterWizardController form() =>
          container.read(registerWizardProvider.notifier);

      /// A street dog on the map at tdr1v9qp; the id it is saved under.
      String streetDog() {
        final id = fofo().draftId;
        form().setKind(DogKind.street);
        return id;
      }

      void moveToKoramangala() => form().setPlace(
          areaLabel: 'Koramangala',
          city: 'Bengaluru',
          cell: 'tdr1tb2x',
          source: PlaceSource.pinned);

      Future<String> lose([Object? error]) async {
        final id = streetDog();
        repo.loseAnswerAs = error ?? TimeoutException('no answer');
        await expectLater(addAgain(), throwsA(anything));
        expect(repo.dogs[id]?.name, 'Fofo');
        expect(pins.cells[id], 'tdr1v9qp');
        return id;
      }

      test('with nothing changed, nothing is written again', () async {
        await lose();
        await addAgain();
        expect(repo.registered, hasLength(1));
        expect(repo.updates, isEmpty);
        expect(pins.writes, 0);
      });

      test('the name and the place are saved', () async {
        final id = await lose();
        form().setName('Fofi');
        moveToKoramangala();
        await addAgain();
        expect(repo.registered, hasLength(1));
        final dog = repo.dogs[id]!;
        expect((dog.name, dog.areaLabel, dog.approxGeohash),
            ('Fofi', 'Koramangala', 'tdr1t'));
        expect(pins.cells[id], 'tdr1tb2x');
      });

      test('also when a gateway gave up on the first Add', () async {
        final id = await lose(
            const PostgrestException(message: 'Gateway Timeout', code: '504'));
        form().setName('Fofi');
        await addAgain();
        expect(repo.dogs[id]?.name, 'Fofi');
      });

      // PostgREST's own codes and Postgres's for a connection that broke.
      for (final code in ['PGRST001', '08006', '57P01']) {
        test('also when the database connection broke ($code)', () async {
          final id =
              await lose(PostgrestException(message: 'connection', code: code));
          form().setName('Fofi');
          await addAgain();
          expect(repo.dogs[id]?.name, 'Fofi');
        });
      }

      test('a dog switched off the map is off the map', () async {
        final id = await lose();
        form().setShowOnMap(false);
        await addAgain();
        expect(pins.cells, isEmpty);
        expect(repo.dogs[id]?.approxGeohash, 'tdr1v');
      });

      test('switched off the map, it leaves this phone’s map too', () async {
        final id = await lose();
        final now = DateTime.now();
        final pin = await pins.watchPin(id).first;
        final map = container.read(pinCacheProvider)..put('tdr1v', [pin!], now);
        expect(map.pins, hasLength(1));
        form().setShowOnMap(false);
        await addAgain();
        expect(map.pins, isEmpty);
      });

      test('switched off the map, it is off it even when another change is '
          'refused', () async {
        final id = await lose();
        form()
          ..setName('Fofi')
          ..setShowOnMap(false);
        repo.updateFailsWith = const PostgrestException(
            message: 'words not allowed', code: '23514');
        await expectLater(addAgain(), throwsA(anything));
        expect(repo.dogs[id]?.name, 'Fofo');
        expect(pins.cells, isEmpty);
      });

      test('switched off the map, also when its pin can’t be read', () async {
        await lose();
        form().setShowOnMap(false);
        pins.unreadable = true;
        await addAgain();
        expect(pins.cells, isEmpty);
      });

      test('a street dog that is a pet after all, still on the map', () async {
        final id = await lose();
        form()
          ..setKind(DogKind.pet)
          ..setShowOnMap(true);
        await addAgain();
        expect(repo.dogs[id]?.kind, DogKind.pet);
        expect(pins.cells[id], 'tdr1v9qp');
      });

      test('a pet after all, off the map: it leaves this phone’s map too',
          () async {
        final id = await lose();
        final pin = await pins.watchPin(id).first;
        final map = container.read(pinCacheProvider)
          ..put('tdr1v', [pin!], DateTime.now());
        form().setKind(DogKind.pet);
        await addAgain();
        expect(pins.cells, isEmpty);
        expect(map.pins, isEmpty);
      });

      test('only the name: the pin, already right, is left alone', () async {
        final id = await lose();
        form().setName('Fofi');
        pins.offline = true;
        await addAgain();
        expect(repo.dogs[id]?.name, 'Fofi');
      });

      test('the dog’s page, read before, shows the new name', () async {
        final id = await lose();
        container.listen(dogByIdProvider(id), (prev, next) {});
        expect((await container.read(dogByIdProvider(id).future))?.name, 'Fofo');
        form().setName('Fofi');
        await addAgain();
        expect((await container.read(dogByIdProvider(id).future))?.name, 'Fofi');
      });

      test('the dog’s page shows the new name, also when the change was saved '
          'without an answer', () async {
        final id = await lose();
        container.listen(dogByIdProvider(id), (prev, next) {});
        expect((await container.read(dogByIdProvider(id).future))?.name, 'Fofo');
        form().setName('Fofi');
        repo.updateLosesAnswer = true;
        await expectLater(addAgain(), throwsA(isA<ChangesNotSaved>()));
        expect(repo.dogs[id]?.name, 'Fofi');
        expect((await container.read(dogByIdProvider(id).future))?.name, 'Fofi');
      });

      test('the first Add lands only while the second is on its way', () async {
        final id = streetDog();
        repo.landLate = true;
        await expectLater(addAgain(), throwsA(isA<TimeoutException>()));
        form().setName('Fofi');
        await addAgain();
        expect(repo.registered.single.details.name, 'Fofo');
        expect(repo.dogs[id]?.name, 'Fofi');
      });

      test('the first Add never lands: the second needs nothing more',
          () async {
        final id = streetDog();
        repo.registerFailsWith = TimeoutException('never arrived');
        await expectLater(addAgain(), throwsA(isA<TimeoutException>()));
        moveToKoramangala();
        pins.offline = true;
        await addAgain();
        expect(pins.cells[id], 'tdr1tb2x');
        expect(repo.updates, isEmpty);
      });

      test('the connection drops before the changes are looked at: not called '
          'done, and Add again saves them', () async {
        final id = streetDog();
        repo.landLate = true;
        await expectLater(addAgain(), throwsA(isA<TimeoutException>()));
        form().setName('Fofi');
        repo.dropsAfterRegister = true;
        await expectLater(addAgain(), throwsA(anything));
        expect(repo.dogs[id]?.name, 'Fofo');
        expect(container.read(registerWizardProvider).name, 'Fofi');

        repo.dropsAfterRegister = repo.unreadable = pins.unreadable = false;
        await addAgain();
        expect(repo.dogs[id]?.name, 'Fofi');
        expect(repo.registered, hasLength(1));
      });

      test('after a clear no, a second Add that is saved is just added',
          () async {
        final id = streetDog();
        repo.registerFailsWith = const PostgrestException(
            message: 'daily limit reached for dogs', code: 'P0429');
        await expectLater(addAgain(), throwsA(isA<PostgrestException>()));
        repo.dropsAfterRegister = true;
        await addAgain();
        expect(repo.dogs[id]?.name, 'Fofo');
        expect(container.read(registerWizardProvider).name, '');
      });

      test('a saved dog is linked to its scan, also when its changes are not '
          'in yet', () async {
        container.read(addDogPrefillProvider.notifier).set(AddDogPrefill(
          photo: _fakePhoto(3),
          cell: 'tdr1v9qp',
          source: HomeSource.here,
          scanId: 'scan1',
        ));
        final id = streetDog();
        repo.loseAnswerAs = TimeoutException('no answer');
        await expectLater(addAgain(), throwsA(anything));
        expect(confirmations.linked, isEmpty);
        final changes = container.read(pinCacheProvider).changes;
        pins.unreadable = true;
        await expectLater(addAgain(), throwsA(anything));
        expect(confirmations.linked, [('scan1', id)]);
        expect(container.read(pinCacheProvider).changes, greaterThan(changes));
      });

      test('a live channel that is slow to close holds nothing up', () async {
        await lose();
        pins.neverCloses = true;
        await addAgain().timeout(const Duration(seconds: 3));
      });

      test('a correction half saved and then undone is undone', () async {
        final id = await lose();
        form()
          ..setName('Fofi')
          ..setShowOnMap(false);
        pins.offline = true;
        await expectLater(addAgain(), throwsA(isA<Exception>()));
        pins.offline = false;
        form()
          ..setName('Fofo')
          ..setShowOnMap(true);
        await addAgain();
        expect(repo.dogs[id]?.name, 'Fofo');
        expect(pins.cells[id], 'tdr1v9qp');
      });
    });

    test('a dog that lands late leaves the next dog\'s form alone (sb44)',
        () async {
      container.read(addDogPrefillProvider.notifier).set(AddDogPrefill(
        photo: _fakePhoto(3),
        cell: 'tdr1v9qp',
        source: HomeSource.here,
        scanId: 'scan1',
      ));
      container.read(registerWizardProvider.notifier)
        ..addBodyPhoto(_fakePhoto(4))
        ..setName('Fofo');
      final hold = Completer<void>();
      repo.photoGate = (_) => hold.future;
      final first = container
          .read(registerControllerProvider.notifier)
          .submit(container.read(registerWizardProvider).toDraft());

      // A slow save: Add dog is closed and opened again for another dog.
      container.read(addDogPrefillProvider.notifier).set(null);
      container.invalidate(registerWizardProvider);
      container.read(registerWizardProvider.notifier)
        ..addBodyPhoto(_fakePhoto(5))
        ..setName('Moti');
      final next = container.read(registerWizardProvider);

      hold.complete();
      final id = await first;
      final after = container.read(registerWizardProvider);
      expect(after.draftId, next.draftId);
      expect(after.name, 'Moti');
      expect(after.bodyPhotos, hasLength(1));
      // The scan is still linked to the dog it was of.
      expect(confirmations.linked, [('scan1', id)]);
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
        mapPinRepositoryProvider
            .overrideWithValue(repo.pins = _FakePins()),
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

  // Round 8 (spec §3.2-3.4): Add dog is a full-screen route over the tabs:
  // the album (or, after a scan, the camera) -> the Details form -> the
  // celebration. The camera is a stand-in here: no platform camera in tests.
  group('Add dog flow (widget)', () {
    late ProviderContainer container;
    late _FakeDogRepository repo;
    late FakeDogVision vision;
    late FakeDogLibrary library;
    var taps = 0;

    setUp(() {
      taps = 0;
      repo = _FakeDogRepository();
      vision = FakeDogVision();
      library = FakeDogLibrary();
    });

    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(810, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      container = ProviderContainer(overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository(
            initialUser: const AppUser(uid: 'me', displayName: 'Asha Rao'))),
        dogRepositoryProvider.overrideWithValue(repo),
        mapPinRepositoryProvider
            .overrideWithValue(repo.pins = _FakePins()),
        dogVisionProvider.overrideWithValue(vision),
        userRepositoryProvider.overrideWithValue(_NoopUserRepository()),
        aiClientProvider.overrideWithValue(_offlineAiClient()),
        confirmationRepositoryProvider
            .overrideWithValue(FakeConfirmationRepository()),
        // No platform GPS: registration must work without a location.
        locationServiceProvider.overrideWithValue(const _NoLocation()),
        placeNamerProvider.overrideWithValue(const _Namer()),
        mapLocationProvider.overrideWithValue(_PinHere()),
        areaGeocoderProvider.overrideWithValue(const _Geocoder()),
        pickerMapBuilderProvider
            .overrideWithValue((props) => const SizedBox(height: 200)),
        dogLibraryProvider.overrideWithValue(library),
        boardRepositoryProvider.overrideWithValue(FakeBoardRepository()),
        addDogOpenerProvider.overrideWithValue(_testOpener),
      ]);
      addTearDown(container.dispose);
      final router = GoRouter(routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('open-add-dog'),
                onPressed: () => context.push('/register'),
                child: const Text('New dog'),
              ),
            ),
          ),
        ),
        // The app's own route (app_router.dart).
        GoRoute(
          path: '/register',
          pageBuilder: (context, state) => CupertinoPage<void>(
            key: state.pageKey,
            name: kAddDogRouteName,
            fullscreenDialog: true,
            child: const RegisterScreen(),
          ),
        ),
        GoRoute(
          path: '/dog/:dogId',
          builder: (context, state) =>
              Text('dog ${state.pathParameters['dogId']}'),
        ),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        // The real app's router watches auth state before any screen builds.
        child: Consumer(builder: (context, ref, _) {
          ref.watch(authControllerProvider);
          return MaterialApp.router(
              theme: buildLightTheme(), routerConfig: router);
        }),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      taps++;
      await tester.pumpAndSettle();
    }

    Future<void> name(WidgetTester tester, String name) async {
      await tap(tester, find.byKey(const Key('register-name')));
      await tester.enterText(find.byKey(const Key('register-name')), name);
      await tester.pumpAndSettle();
    }

    WizardState wizard() => container.read(registerWizardProvider);

    /// What a scan that was none of the dogs on file hands Add dog.
    void scannedInLajpatNagar() =>
        container.read(addDogPrefillProvider.notifier).set(AddDogPrefill(
              photo: _fakePhoto(1),
              cell: encodeGeohash(_lajpat.lat, _lajpat.lon, precision: 8),
              source: HomeSource.here,
              scanId: 'scan-1',
            ));

    /// Two dog photos in the album, both taken in Lajpat Nagar unless
    /// [secondAt] says otherwise.
    (CameraShot, CameraShot) albumOfTwo([({double lat, double lon})? secondAt]) {
      final b = secondAt ?? _lajpat;
      final a = CameraShot(
          bytes: _fakePhoto(2),
          source: ShotSource.library,
          photoPlace: ScanPlace(lat: _lajpat.lat, lon: _lajpat.lon));
      final c = CameraShot(
          bytes: _fakePhoto(3),
          source: ShotSource.library,
          photoPlace: ScanPlace(lat: b.lat, lon: b.lon));
      library
        ..photos = [
          LibraryPhoto(id: 'a', thumb: _fakePhoto(2), dog: true),
          LibraryPhoto(id: 'b', thumb: _fakePhoto(3), dog: true),
        ]
        ..shots.addAll({'a': a, 'b': c});
      return (a, c);
    }

    Future<void> pickTwo(WidgetTester tester) async {
      await tap(tester, find.byKey(const Key('open-add-dog')));
      await tap(tester, find.byKey(const ValueKey('library:a')));
      await tap(tester, find.byKey(const ValueKey('library:b')));
      await tap(tester, find.text('${CameraWords.next} (2)'));
    }

    testWidgets('largest text on a small phone: "Add Laddu" is whole (sb52)',
        (tester) async {
      albumOfTwo();
      await pump(tester);
      await pickTwo(tester);
      await name(tester, 'Laddu');
      smallPhoneLargestText(tester);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final words = find.text('Add Laddu');
      final para = tester.renderObject<RenderParagraph>(
          find.descendant(of: words, matching: find.byType(RichText)));
      expect(para.didExceedMaxLines, isFalse);
      expect(para.size.height,
          greaterThanOrEqualTo(para.getMinIntrinsicHeight(para.size.width)));
      final button = tester.getRect(find.byKey(const Key('register-add')));
      final r = tester.getRect(words);
      expect(r.top, greaterThanOrEqualTo(button.top));
      expect(r.bottom, lessThanOrEqualTo(button.bottom));
    });

    testWidgets('large text: Sex, Age, Ear notch and Collar are whole (sb52)',
        (tester) async {
      albumOfTwo();
      await pump(tester);
      await pickTwo(tester);
      smallPhoneLargestText(tester);
      for (final scale in [1.5, 2.0, 3.1]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpAndSettle();
        for (final label in ['Sex', 'Age', 'Ear notch', 'Collar']) {
          await tester.scrollUntilVisible(find.text(label), 60,
              scrollable: find.byType(Scrollable).first);
          await tester.pumpAndSettle();
          expectWhole(tester, label);
        }
        expect(tester.takeException(), isNull, reason: 'x$scale');
        await tester.drag(
            find.byType(Scrollable).first, const Offset(0, 5000));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('short traits share a row (sb47)', (tester) async {
      albumOfTwo();
      await pump(tester);
      await pickTwo(tester);
      final friendly = find.byKey(const Key('tag-friendly'));
      await tester.ensureVisible(friendly);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(const Key('tag-shy'))).dy,
          tester.getTopLeft(friendly).dy);
      expect(tester.getSize(friendly).height, greaterThanOrEqualTo(44));
    });

    testWidgets('none of these: a scan to an added dog in 6 taps',
        (tester) async {
      await pump(tester);
      scannedInLajpatNagar();
      taps = 1; // "None of these" on the scan result (pick_view_test).

      await tap(tester, find.byKey(const Key('open-add-dog'))); // New dog
      expect(find.text('shots: 1'), findsOneWidget,
          reason: 'the camera opens with the scan photo in its strip');
      await tap(tester, find.byKey(const Key('fake-shutter')));
      await tap(tester, find.byKey(const Key('fake-next')));
      expect(find.byKey(const Key('details-title')), findsWidgets);
      expect(find.textContaining('Lajpat Nagar'), findsWidgets,
          reason: 'where the scan was is the place');
      await name(tester, 'Laddu');
      expect(find.text('Add Laddu'), findsOneWidget);
      await tap(tester, find.byKey(const Key('register-add')));

      expect(taps, lessThanOrEqualTo(6));
      expect(repo.registered, hasLength(1));
      final draft = repo.registered.single;
      expect(draft.details.name, 'Laddu');
      expect(draft.bodyPhotos, hasLength(2));
      expect(draft.placeSource, PlaceSource.here);
      expect(find.byKey(const Key('celebration-title')), findsOneWidget);
      // R9-10: the stamp is a pencil box, the level bar a pencil loop.
      final stamp = tester
          .widget<PencilBorder>(find.byKey(const Key('celebration-stamp')));
      expect(stamp.shape, PencilShape.rect);
      expect(stamp.width, 2);
      final bar = tester
          .widget<CustomPaint>(find.byKey(const Key('celebration-level-bar')));
      expect((bar.foregroundPainter! as PencilPainter).shape,
          PencilShape.stadium);

      await tap(tester, find.byKey(const Key('celebration-done')));
      expect(find.byKey(const Key('open-add-dog')), findsOneWidget,
          reason: 'Done goes back to where Add dog was opened');
      expect(find.byKey(const Key('celebration-title')), findsNothing);
      expect(container.read(addDogPrefillProvider), isNull);
    });

    // Android's Back. Under the page is the Details form of the dog just
    // added, which has nothing left to do.
    testWidgets('Back on the page after an Add does what Done does (sb49)',
        (tester) async {
      albumOfTwo();
      await pump(tester);
      await pickTwo(tester);
      await name(tester, 'Bruno');
      await tap(tester, find.byKey(const Key('register-add')));
      expect(find.byKey(const Key('celebration-title')), findsOneWidget);

      await tester.binding.handlePopRoute();
      // Not pumpAndSettle: the form's spinner never settles.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const Key('celebration-title')), findsNothing);
      expect(find.byKey(const Key('details-title')), findsNothing);
      expect(find.byKey(const Key('open-add-dog')), findsOneWidget);
    });

    testWidgets('a screen reader can press the place row and Add', (tester) async {
      final semantics = tester.ensureSemantics();
      albumOfTwo();
      await pump(tester);
      await pickTwo(tester);
      await name(tester, 'Bruno');
      expect(deadButtons(tester), isEmpty);
      tester.semantics.tap(find.semantics.byLabel('Add Bruno'));
      await tester.pumpAndSettle();
      expect(repo.registered, hasLength(1));
      semantics.dispose();
    });

    testWidgets('album: Add waits for a name; the form fills the draft; '
        'Add another starts again', (tester) async {
      albumOfTwo();
      await pump(tester);
      await pickTwo(tester);
      expect(find.text(DetailsWords.title), findsWidgets,
          reason: 'the large title and the collapsed one');
      expect(wizard().placeSource, PlaceSource.photo);

      // 2 photos, a kind (Street dog by default) and a place, but no name.
      await tap(tester, find.byKey(const Key('register-add')));
      expect(repo.registered, isEmpty);

      await name(tester, 'Bruno');
      expect(find.byKey(const Key('details-title')), findsWidgets);
      expect(find.text('Bruno'), findsWidgets, reason: 'the title is the name');
      for (final k in [
        'sex-female',
        'age-puppy',
        'ear-yes',
        'collar-no',
        'tag-friendly',
        'tag-food-loving',
      ]) {
        await tap(tester, find.byKey(Key(k)));
      }
      await tester.enterText(
          find.byKey(const Key('register-notes')), 'White socks');
      final firstDraft = wizard().draftId;
      await tap(tester, find.byKey(const Key('register-add')));

      final d = repo.registered.single;
      expect(d.details.name, 'Bruno');
      expect(d.details.sex, 'female');
      expect(d.details.ageBand, 'puppy');
      expect(d.details.earNotch, 'yes');
      expect(d.details.collar, 'no');
      expect(d.details.temperamentTags, ['friendly', 'food-loving']);
      expect(d.details.notes, 'White socks');
      expect(d.placeSource, PlaceSource.photo);

      await tap(tester, find.byKey(const Key('celebration-add-another')));
      expect(find.byKey(const Key('celebration-title')), findsNothing);
      expect(find.byKey(const ValueKey('library:a')), findsOneWidget,
          reason: 'back on the album');
      expect(wizard().shots, isEmpty);
      expect(wizard().draftId, isNot(firstDraft));
    });

    testWidgets('a photo says what it is and offers its menu by ear (sb47)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      albumOfTwo();
      await pump(tester);
      await pickTwo(tester);
      final photo = find.semantics.byLabel(RegExp('^Key photo, Dog photo'));
      expect(photo, findsOne);
      tester.semantics.customAction(
          photo, const CustomSemanticsAction(label: 'Make key, frame or remove'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('photo-remove')), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('every control on the form has a name of its own', (tester) async {
      final semantics = tester.ensureSemantics();
      albumOfTwo();
      await pump(tester);
      await pickTwo(tester);
      expect(badNames(tester), isEmpty, reason: 'nothing typed yet');
      await name(tester, 'Bruno');
      await tester.enterText(find.byKey(const Key('register-notes')), 'White socks');
      await tester.pumpAndSettle();
      expect(badNames(tester), isEmpty, reason: 'the fields filled in');
      semantics.dispose();
    });

    testWidgets('a photo also says how its upload goes (sb47)', (tester) async {
      final semantics = tester.ensureSemantics();
      repo = _UploadingDogRepository();
      albumOfTwo();
      await pump(tester);
      // Photos are only sent for somebody signed in.
      container.listen(authControllerProvider, (_, _) {});
      await tester.pump();
      await pickTwo(tester);
      // What a screen reader is given: the merged data, not the node's own.
      final photo = tester
          .getSemantics(find.byKey(const Key('strip-photo-0')))
          .getSemanticsData();
      expect(photo.label,
          matches(RegExp(r'^Key photo, Dog photo\s+(Uploading|Uploaded)$')));
      semantics.dispose();
    });

    testWidgets('long-press: Make key and Remove; NO DOG? on flagged photos',
        (tester) async {
      vision.result = const DogCheck(verdict: DogVerdict.noDog);
      final (a, b) = albumOfTwo();
      await pump(tester);
      await pickTwo(tester);
      expect(find.text('NO DOG?'), findsNWidgets(2));
      expect(find.text('KEY'), findsOneWidget);

      await tester.longPress(find.byKey(const Key('strip-photo-1')));
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const Key('photo-make-key')));
      expect(wizard().shots.first, same(b));

      await tester.longPress(find.byKey(const Key('strip-photo-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('photo-make-key')), findsNothing,
          reason: 'it is the key photo already');
      await tap(tester, find.byKey(const Key('photo-remove')));
      expect(wizard().shots, [same(a)]);

      // One photo is too few, whatever else is filled in.
      await name(tester, 'Bruno');
      await tap(tester, find.byKey(const Key('register-add')));
      expect(repo.registered, isEmpty);
    });

    testWidgets('photos from two places: the form asks which is right',
        (tester) async {
      albumOfTwo((lat: 11.97, lon: 92.99)); // Havelock Island
      await pump(tester);
      await pickTwo(tester);
      expect(find.byKey(const Key('place-question')), findsOneWidget);
      await tap(tester, find.byKey(const Key('place-answer-photo')));
      expect(find.byKey(const Key('place-question')), findsNothing);
      expect(wizard().question, isNull);
      expect(wizard().place, isNotNull);
    });

    testWidgets('a failed Add keeps the draft; Add again adds it (AC6)',
        (tester) async {
      repo.failFirstRegister = true;
      await pump(tester);
      scannedInLajpatNagar();
      await tap(tester, find.byKey(const Key('open-add-dog')));
      await tap(tester, find.byKey(const Key('fake-shutter')));
      await tap(tester, find.byKey(const Key('fake-next')));
      await name(tester, 'Laddu');

      await tap(tester, find.byKey(const Key('register-add')));
      expect(find.textContaining('Couldn’t add Laddu'), findsOneWidget);
      expect(find.byKey(const Key('details-title')), findsWidgets);
      expect(wizard().name, 'Laddu');
      expect(repo.registered, isEmpty, reason: 'atomic: nothing partial');

      await tap(tester, find.byKey(const Key('register-add')));
      expect(repo.registered, hasLength(1));
      expect(find.byKey(const Key('celebration-title')), findsOneWidget);
    });

    testWidgets('a dog that is saved is never called "not added": only its '
        'last changes are missing (sb49)', (tester) async {
      repo.loseAnswerAs = TimeoutException('no answer');
      await pump(tester);
      scannedInLajpatNagar();
      await tap(tester, find.byKey(const Key('open-add-dog')));
      await tap(tester, find.byKey(const Key('fake-shutter')));
      await tap(tester, find.byKey(const Key('fake-next')));
      await name(tester, 'Laddu');
      await tap(tester, find.byKey(const Key('register-add')));
      expect(find.textContaining('Couldn’t add Laddu'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();

      repo.pins!.unreadable = true;
      await tap(tester, find.byKey(const Key('register-add')));
      expect(find.textContaining('Couldn’t add'), findsNothing);
      expect(find.textContaining('Laddu is added.'), findsOneWidget);
      expect(find.byKey(const Key('details-title')), findsWidgets);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();

      repo.pins!.unreadable = false;
      await tap(tester, find.byKey(const Key('register-add')));
      expect(find.byKey(const Key('celebration-title')), findsOneWidget);
      expect(repo.registered, hasLength(1));
    });

    testWidgets('who left while Add ran is told that the last changes are '
        'missing (sb49)', (tester) async {
      repo.loseAnswerAs = TimeoutException('no answer');
      await pump(tester);
      scannedInLajpatNagar();
      await tap(tester, find.byKey(const Key('open-add-dog')));
      await tap(tester, find.byKey(const Key('fake-shutter')));
      await tap(tester, find.byKey(const Key('fake-next')));
      await name(tester, 'Laddu');
      await tap(tester, find.byKey(const Key('register-add')));
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();

      final held = repo.held = Completer<void>();
      await tester.tap(find.byKey(const Key('register-add')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const Key('fake-cancel')));
      await tap(tester, find.text('Discard'));
      expect(find.byKey(const Key('open-add-dog')), findsOneWidget);

      // The dog is found; its pin can't be read.
      repo.pins!.unreadable = true;
      held.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Laddu is added'), findsOneWidget);
    });

    testWidgets('a refused Add says why, not "check your connection" (H3)',
        (tester) async {
      repo.registerFailsWith = const PostgrestException(
          message: 'daily limit reached for dogs', code: 'P0429');
      await pump(tester);
      scannedInLajpatNagar();
      await tap(tester, find.byKey(const Key('open-add-dog')));
      await tap(tester, find.byKey(const Key('fake-shutter')));
      await tap(tester, find.byKey(const Key('fake-next')));
      await name(tester, 'Laddu');

      await tap(tester, find.byKey(const Key('register-add')));
      expect(find.textContaining('as many dogs as you can today'),
          findsOneWidget);
      expect(find.textContaining('Check your connection'), findsNothing);
      expect(wizard().name, 'Laddu');
    });

    testWidgets('a slur in the name or the notes is refused before anything '
        'is sent', (tester) async {
      await pump(tester);
      scannedInLajpatNagar();
      await tap(tester, find.byKey(const Key('open-add-dog')));
      await tap(tester, find.byKey(const Key('fake-shutter')));
      await tap(tester, find.byKey(const Key('fake-next')));
      final notes = find.byKey(const Key('register-notes'));

      await name(tester, 'B1tch');
      await tap(tester, find.byKey(const Key('register-add')));
      expect(find.text(kDogWordsMessage), findsOneWidget);
      expect(repo.registered, isEmpty);

      await name(tester, 'Laddu');
      await tester.enterText(notes, 'owned by a bastard');
      await tap(tester, find.byKey(const Key('register-add')));
      expect(repo.registered, isEmpty);

      await tester.enterText(notes, 'White socks');
      await tap(tester, find.byKey(const Key('register-add')));
      expect(repo.registered.single.details.name, 'Laddu');
    });

    testWidgets('a key photo held for review is marked IN REVIEW (H3)',
        (tester) async {
      repo.registerFailsWith = const KeyPhotoInReviewException();
      await pump(tester);
      scannedInLajpatNagar();
      await tap(tester, find.byKey(const Key('open-add-dog')));
      await tap(tester, find.byKey(const Key('fake-shutter')));
      await tap(tester, find.byKey(const Key('fake-next')));
      await name(tester, 'Laddu');

      await tap(tester, find.byKey(const Key('register-add')));
      expect(find.textContaining('key photo is waiting for a quick review'),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const Key('strip-photo-0')),
              matching: find.text('IN REVIEW')),
          findsOneWidget);
      expect(repo.registered, isEmpty);
    });

    testWidgets('a pet goes on the map only after the warning',
        (tester) async {
      await pump(tester);
      scannedInLajpatNagar();
      await tap(tester, find.byKey(const Key('open-add-dog')));
      await tap(tester, find.byKey(const Key('fake-next')));
      await tap(tester, find.byKey(const Key('kind-pet')));
      expect(wizard().kind, DogKind.pet);
      expect(wizard().onMap, isFalse, reason: 'a pet starts off the map');

      await tap(tester, find.byKey(const Key('register-map-switch')));
      expect(find.text('Put your pet on the map?'), findsOneWidget);
      await tap(tester, find.text('Show the area'));
      expect(wizard().onMap, isTrue);
    });

    testWidgets('Cancel after coming back from Details asks first (M1)',
        (tester) async {
      await pump(tester);
      scannedInLajpatNagar(); // the camera opens from a scan
      await tap(tester, find.byKey(const Key('open-add-dog')));
      await tap(tester, find.byKey(const Key('fake-shutter')));
      await tap(tester, find.byKey(const Key('fake-next')));
      await name(tester, 'Laddu');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const Key('fake-cancel')));
      expect(find.text('Discard this dog?'), findsOneWidget);
      await tap(tester, find.text('Keep adding'));
      expect(wizard().name, 'Laddu');
      expect(find.byKey(const Key('fake-cancel')), findsOneWidget);

      await tap(tester, find.byKey(const Key('fake-cancel')));
      await tap(tester, find.text('Discard'));
      expect(find.byKey(const Key('open-add-dog')), findsOneWidget);
      expect(repo.registered, isEmpty);
    });

    testWidgets('a double tap on Next opens Details once (L2)', (tester) async {
      await pump(tester);
      scannedInLajpatNagar(); // the camera opens from a scan
      await tap(tester, find.byKey(const Key('open-add-dog')));
      await tap(tester, find.byKey(const Key('fake-shutter')));
      final next = find.byKey(const Key('fake-next'));
      await tester.tap(next);
      await tester.tap(next, warnIfMissed: false);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fake-next')), findsOneWidget,
          reason: 'one back is the camera again, not a second Details');
    });

    testWidgets('ear notch (i) explains it; Cancel on the camera closes',
        (tester) async {
      await pump(tester);
      scannedInLajpatNagar();
      await tap(tester, find.byKey(const Key('open-add-dog')));
      await tap(tester, find.byKey(const Key('fake-next')));
      await tap(tester, find.byKey(const Key('ear-notch-info')));
      expect(
          find.text('A small V cut in one ear: the dog has been sterilised.'),
          findsOneWidget);
      await tap(tester, find.byKey(const Key('ear-notch-ok')));
      expect(find.text('Ear notch'), findsOneWidget, reason: 'the row only');

      // Back to the camera (swipe back, Android's back), then Cancel.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const Key('fake-cancel')));
      expect(find.byKey(const Key('open-add-dog')), findsOneWidget);
      expect(repo.registered, isEmpty);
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

    test('closing Add dog empties the wizard', () {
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
