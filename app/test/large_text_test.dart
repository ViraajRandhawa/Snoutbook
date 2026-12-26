import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/board/board_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/data/users/username_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/auth/application/claim_gate.dart';
import 'package:pawid/features/auth/presentation/finishing_setup_screen.dart';
import 'package:pawid/features/board/presentation/rank_ladder.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/presentation/dog_map_view.dart';
import 'package:pawid/features/map/presentation/map_screen.dart';
import 'package:pawid/features/my_dogs/presentation/my_dogs_screen.dart';
import 'package:pawid/features/scan/presentation/scan_wait.dart';
import 'package:pawid/features/shell/presentation/name_sheet.dart';
import 'package:pawid/features/username/presentation/username_sheet.dart';
import 'package:pawid/features/welcome/presentation/welcome_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_board_repository.dart';
import 'fakes/fake_username_repository.dart';

/// The smallest iPhone with text at 200 %: nothing runs off the screen and
/// every button can be reached and read (sb47).
class _ClaimFailed extends ClaimGateNotifier {
  @override
  ClaimGate build() => ClaimGate.failed;
}

class _Location implements MapLocation {
  @override
  Future<MapAccess> access({required bool ask}) async => MapAccess.granted;

  @override
  Future<({double lat, double lon})?> roughPosition() async =>
      (lat: 12.9716, lon: 77.5946);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Pins implements MapPinRepository {
  _Pins(this.pins);

  final List<MapPin> pins;

  @override
  Future<List<MapPin>> pinsIn(String prefix) async =>
      [for (final p in pins) if (p.cell.startsWith(prefix)) p];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _MyDogs implements DogRepository {
  @override
  Stream<List<Dog>> watchMyDogs(String uid) => Stream.value([
        Dog.fromMap('a', {
          'name': 'Moti',
          'registeredBy': uid,
          'areaLabel': _area,
          'homeSource': HomeSource.pin,
        }),
      ]);

  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) => Stream.value(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

const _area = 'Thiruvanmiyur Kalakshetra Colony';

/// As long as a dog's name may be.
const _long = 'Venkatanarasimharajuvaripeta Lakshminara';

final _onePixel = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> show(WidgetTester tester, Widget home,
      {ProviderScope Function(Widget child)? scope, double text = 2}) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = MaterialApp(theme: buildLightTheme(), home: home);
    await tester
        .pumpWidget(scope?.call(app) ?? ProviderScope(child: app));
    await tester.pump();
  }

  /// [finder] is whole on the screen (after a scroll, if there is one).
  Future<void> reach(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump(const Duration(seconds: 1));
    final box = tester.getRect(finder);
    expect(box.top, greaterThanOrEqualTo(0), reason: '$finder');
    expect(box.bottom, lessThanOrEqualTo(568), reason: '$finder');
    expect(finder.hitTestable(), findsOneWidget);
  }

  testWidgets('setup that failed: Try again and Sign out can be reached',
      (tester) async {
    await show(tester, const FinishingSetupScreen(),
        scope: (child) => ProviderScope(
            overrides: [claimGateProvider.overrideWith(_ClaimFailed.new)],
            child: child));
    expect(tester.takeException(), isNull);
    await reach(tester, find.byKey(const Key('claim-retry')));
    await reach(tester, find.text('Sign out'));
  });

  testWidgets('My dogs: the place of a dog can be read whole', (tester) async {
    await show(
      tester,
      const MyDogsScreen(),
      scope: (child) => ProviderScope(overrides: [
        currentUserProvider
            .overrideWithValue(const AppUser(uid: 'me', displayName: 'Asha')),
        dogRepositoryProvider.overrideWithValue(_MyDogs()),
      ], child: child),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(
        tester
            .renderObject<RenderParagraph>(find.descendant(
                of: find.text(_area), matching: find.byType(RichText)))
            .didExceedMaxLines,
        isFalse);
  });

  testWidgets('the ranks: their names stand apart', (tester) async {
    await show(
      tester,
      const Scaffold(
        body: SingleChildScrollView(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: RankLadder(points: 480),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
    final names = ['Pup', 'Sniffer', 'Tracker', 'Ranger', 'leader'];
    for (var i = 1; i < names.length; i++) {
      expect(
          tester.getRect(find.text(names[i])).left -
              tester.getRect(find.text(names[i - 1])).right,
          greaterThanOrEqualTo(4),
          reason: '${names[i - 1]} and ${names[i]}');
    }
  });

  testWidgets('the slow scan: every ticked line fits', (tester) async {
    await show(tester, Scaffold(body: ScanWaitView(photo: _onePixel)));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(tester.takeException(), isNull);
    expect(find.text('LOOKING FOR THE DOG'), findsOneWidget);
  });

  testWidgets('the first page of the intro fits', (tester) async {
    await show(tester, const WelcomeScreen());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  for (final (name, sheet, save) in [
    (
      'name',
      const NameSheet(uid: 'me', askUsername: true, prefill: _long),
      'name-sheet-save'
    ),
    (
      'username',
      const UsernameSheet(uid: 'me', optional: true),
      'username-sheet-save'
    ),
  ]) {
    testWidgets('Save on the $name sheet is not cut', (tester) async {
      await show(
        tester,
        Scaffold(body: Align(alignment: Alignment.bottomCenter, child: sheet)),
        scope: (child) => ProviderScope(overrides: [
          boardRepositoryProvider.overrideWithValue(FakeBoardRepository()),
          usernameRepositoryProvider
              .overrideWithValue(FakeUsernameRepository()),
          currentUserProvider.overrideWithValue(
              const AppUser(uid: 'me', displayName: 'Asha')),
        ], child: child),
      );
      await tester.pumpAndSettle();
      final label = tester.renderObject<RenderParagraph>(find.descendant(
          of: find.byKey(Key(save)), matching: find.byType(RichText)));
      expect(label.size.height,
          greaterThanOrEqualTo(label.getMaxIntrinsicHeight(label.size.width)));
    });
  }

  // 200 % and the largest size an iPhone has.
  for (final text in [2.0, 3.1]) {
    testWidgets(
        'a walk of ten long names at ${text}x: the maps button stays on the '
        'screen', (tester) async {
      late DogMapProps props;
      final now = DateTime.utc(2026, 12, 25, 12);
      await show(
        tester,
        MapScreen(
          clock: () => now,
          sheetBodyBuilder: (_, controller) => ListView(controller: controller),
          mapBuilder: (p) {
            props = p;
            return const SizedBox.expand();
          },
        ),
        scope: (child) => ProviderScope(overrides: [
          mapLocationProvider.overrideWithValue(_Location()),
          mapPinRepositoryProvider.overrideWithValue(_Pins([
            for (var i = 0; i < 10; i++)
              MapPin(
                dogId: 'd$i',
                cell: encodeGeohash(12.9716 + i * 0.001, 77.5946, precision: 7),
                kind: DogKind.street,
                name: _long,
                seenAt: now,
                expireAt: now.add(MapPin.lifetime),
              ),
          ])),
          dogByIdProvider.overrideWith((ref, id) async => Dog(
                id: id,
                name: _long,
                status: 'active',
                sex: 'unknown',
                ageBand: 'adult',
                earNotch: 'unsure',
                collar: 'unsure',
                temperamentTags: const [],
                registeredBy: 'owner',
              )),
        ], child: child),
        text: text,
      );
      await tester.pump();
      props.onReady();
      props.onIdle((
        south: 12.96,
        west: 77.58,
        north: 12.99,
        east: 77.61,
        zoom: 15,
      ));
      await tester.pumpAndSettle();
      for (var i = 0; i < 10; i++) {
        props.onPinTap('d$i');
        await tester.pumpAndSettle();
        // The sheet's own header fits too, long name and all.
        expect(tester.takeException(), isNull);
        tester
            .widget<ButtonStyleButton>(find.byKey(const Key('walk-toggle')))
            .onPressed!();
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Plan the walk'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final open = find.textContaining('Open in ');
      expect(tester.getRect(open).bottom, lessThanOrEqualTo(568));
      expect(open.hitTestable(), findsOneWidget);
      // The length and time are a scroll away, not gone.
      await reach(tester, find.byKey(const Key('walk-summary')));
    });
  }
}
