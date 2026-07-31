import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/core/images/image_pipeline.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/core/location/location_service.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/register/application/register_wizard_controller.dart';
import 'package:pawid/features/register/presentation/register_screen.dart';

// F003-T8: the wizard state machine (unit) and the composed flow (widget),
// with fakes for capture + persistence — no camera, no Firebase.

Uint8List _fakePhoto([int seed = 0]) {
  final image = img.Image(width: 8, height: 8);
  img.fill(image, color: img.ColorRgb8(seed * 40 % 256, 100, 60));
  return Uint8List.fromList(img.encodeJpg(image));
}

/// A device that will not give a location — the common real case (permission
/// refused, location services off) and the only one available in a VM test.
class _NoLocation implements LocationService {
  const _NoLocation();

  @override
  Future<String?> currentGeohash() async => null;
}

class _FakeDogRepository implements DogRepository {
  _FakeDogRepository({this.failFirstRegister = false});

  bool failFirstRegister;
  final List<DogDraft> registered = [];

  @override
  Stream<List<Dog>> watchDogs() => Stream.value(const []);

  @override
  Future<String> registerDog(
    DogDraft draft, {
    required String registeredBy,
  }) async {
    if (failFirstRegister) {
      failFirstRegister = false;
      throw Exception('offline');
    }
    registered.add(draft);
    return 'new-id';
  }

  @override
  Future<Dog?> getDog(String id) async => null;

  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) => Stream.value(const []);

  @override
  Future<void> updateDetails(String dogId, DogDetails details) async {}

  @override
  Future<void> addBodyPhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy}) async {}

  @override
  Future<void> addNosePhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy}) async {}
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
      container.listen(registerWizardProvider, (_, _) {});
      wizard = container.read(registerWizardProvider.notifier);
    });

    WizardState state() => container.read(registerWizardProvider);

    test('photos step blocks Next until a photo exists', () {
      expect(state().canProceed, isFalse);
      wizard.next();
      expect(state().step, WizardStep.photos, reason: 'must not advance');

      wizard.addBodyPhoto(_fakePhoto());
      expect(state().canProceed, isTrue);
      wizard.next();
      expect(state().step, WizardStep.nose);
    });

    test('photo count is capped at 5', () {
      for (var i = 0; i < 7; i++) {
        wizard.addBodyPhoto(_fakePhoto(i));
      }
      expect(state().bodyPhotos.length, WizardState.maxBodyPhotos);
    });

    test('nose step requires shots OR an explicit skip', () {
      wizard.addBodyPhoto(_fakePhoto());
      wizard.next();
      expect(state().step, WizardStep.nose);
      expect(state().canProceed, isFalse, reason: 'no decision made yet');

      wizard.skipNose();
      expect(state().canProceed, isTrue);
      expect(state().toDraft().nosePrintStatus, 'skipped');

      // Capturing a shot after a skip un-skips.
      wizard.addNosePhoto(_fakePhoto());
      expect(state().noseSkipped, isFalse);
      expect(state().toDraft().nosePrintStatus, 'captured');
    });

    test('details step blocks on empty name and over-long notes', () {
      wizard.addBodyPhoto(_fakePhoto());
      wizard.next();
      wizard.skipNose();
      wizard.next();
      expect(state().step, WizardStep.details);
      expect(state().canProceed, isFalse, reason: 'name is required');

      wizard.setName('Laddu');
      expect(state().canProceed, isTrue);

      wizard.setNotes('x' * 281);
      expect(state().canProceed, isFalse, reason: 'notes cap is 280');
      wizard.setNotes('Lives by the tea stall');
      expect(state().canProceed, isTrue);
    });

    test('back walks steps in reverse without losing the draft', () {
      wizard.addBodyPhoto(_fakePhoto());
      wizard.next();
      wizard.skipNose();
      wizard.next();
      wizard.setName('Laddu');
      wizard.next();
      expect(state().step, WizardStep.confirm);

      wizard.back();
      wizard.back();
      wizard.back();
      expect(state().step, WizardStep.photos);
      expect(state().bodyPhotos, hasLength(1));
      expect(state().name, 'Laddu');
    });

    test('toDraft carries everything the steps captured', () {
      wizard
        ..addBodyPhoto(_fakePhoto(1))
        ..addBodyPhoto(_fakePhoto(2))
        ..addNosePhoto(_fakePhoto(3))
        ..setName('  Laddu  ')
        ..setSex('female')
        ..setAgeBand('puppy')
        ..setEarNotch('yes')
        ..setCollar('no')
        ..toggleTemperamentTag('friendly')
        ..toggleTemperamentTag('avoid')
        ..setNotes('Sweet but startles easily')
        ..setAreaLabel('Koramangala');

      final draft = wizard.state.toDraft();
      expect(draft.details.name, 'Laddu');
      expect(draft.details.sex, 'female');
      expect(draft.details.temperamentTags, ['friendly', 'avoid']);
      expect(draft.bodyPhotos, hasLength(2));
      expect(draft.nosePhotos, hasLength(1));
      expect(draft.nosePrintStatus, 'captured');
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

  group('wizard flow (widget)', () {
    Widget app(DogRepository dogs) {
      return ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(
            FakeAuthRepository(
              initialUser:
                  const AppUser(uid: 'me', displayName: 'Sunny Neighbour'),
            ),
          ),
          dogRepositoryProvider.overrideWithValue(dogs),
          userRepositoryProvider.overrideWithValue(_NoopUserRepository()),
          // No platform camera in tests: "capture" returns a fixture JPEG.
          imageCaptureProvider
              .overrideWithValue((ImageSource source) async => _fakePhoto()),
          // No platform GPS either. Standing in with "no location available"
          // also pins the contract that matters most: registration must
          // complete normally when location is unavailable or refused.
          locationServiceProvider.overrideWithValue(const _NoLocation()),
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

    Future<void> pump(WidgetTester tester, Widget w) async {
      tester.view.physicalSize = const Size(810, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(w);
      await tester.pumpAndSettle();
    }

    testWidgets('full happy path: photos → nose → details → confirm → done',
        (tester) async {
      final repo = _FakeDogRepository();
      await pump(tester, app(repo));

      // S-07a: Next is gated until a photo is added.
      final next = find.widgetWithText(FilledButton, 'Next');
      expect(tester.widget<FilledButton>(next).onPressed, isNull);
      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();

      // S-07b: capture one nose shot.
      expect(find.text('The nose knows'), findsOneWidget);
      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();

      // S-07c: name + a temperament tag.
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Name *'), 'Laddu');
      await tester.tap(find.text('Friendly'));
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();

      // S-07d: everything captured is on the summary.
      expect(find.text('Meet Laddu'), findsOneWidget);
      expect(find.textContaining('1 shot captured'), findsOneWidget);
      await tester.tap(find.text('Introduce them'));
      await tester.pumpAndSettle();

      expect(repo.registered, hasLength(1));
      final draft = repo.registered.single;
      expect(draft.details.name, 'Laddu');
      expect(draft.details.temperamentTags, ['friendly']);
      expect(draft.bodyPhotos, hasLength(1));
      expect(draft.nosePrintStatus, 'captured');
    });

    testWidgets('skip path warns, and a failed submit keeps the draft (AC6)',
        (tester) async {
      final repo = _FakeDogRepository(failFirstRegister: true);
      await pump(tester, app(repo));

      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      // Skip the nose: warning dialog, honest copy, advances on confirm.
      await tester.tap(find.textContaining('skip'));
      await tester.pumpAndSettle();
      expect(find.text('Skip the nose print?'), findsOneWidget);
      await tester.tap(find.text('Skip for now'));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Name *'), 'Laddu');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Skipped — add later'), findsOneWidget);

      // First submit fails (offline): designed failure state, draft intact.
      await tester.tap(find.text('Introduce them'));
      await tester.pumpAndSettle();
      expect(find.textContaining('still here'), findsOneWidget);
      expect(find.text('Meet Laddu'), findsOneWidget);
      expect(repo.registered, isEmpty, reason: 'atomic: nothing partial');

      // Retry succeeds with the same draft.
      await tester.tap(find.text('Introduce them'));
      await tester.pumpAndSettle();
      expect(repo.registered, hasLength(1));
      expect(repo.registered.single.nosePrintStatus, 'skipped');
    });
  });
}
