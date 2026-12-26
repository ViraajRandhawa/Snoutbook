// THROWAWAY (sb51): pictures of "Which dog?" when some of the dogs around
// couldn't be read. No backend.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pawid/core/location/scan_place.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/theme/font_licenses.dart';
import 'package:pawid/core/widgets/notebook/notebook_paper.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/features/scan/presentation/scan_result_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _phone = String.fromEnvironment('PHONE');
// A simulator's app reads the Mac's own files.
const _photos = '/Users/runner/work/Snoutbook/Snoutbook/tools/fixtures/store-dogs';

Uint8List _jpeg(String name) => File('$_photos/$name.jpg').readAsBytesSync();

Dog _dog(String id, String name) => Dog(
      id: id,
      name: name,
      status: 'active',
      sex: 'unknown',
      ageBand: 'adult',
      earNotch: 'no',
      collar: 'no',
      temperamentTags: const [],
      registeredBy: 'alice',
      photoBase64: base64Encode(_jpeg('$id-1')),
      primaryPhotoId: '$id-1',
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('pictures', (tester) async {
    SharedPreferences.setMockInitialValues({});
    configureNotebookFonts();
    Future<void> wait(int ms) async {
      for (var i = 0; i < ms ~/ 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final dogs = [_dog('biscuit', 'Biscuit'), _dog('sheru', 'Sheru'), _dog('chai', 'Chai')];
    for (final (name, text, dark) in [('text10', 1.0, false), ('text16', 1.6, false), ('dark', 1.0, true)]) {
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          authRepositoryProvider.overrideWithValue(
              FakeAuthRepository(initialUser: const AppUser(uid: 'me', displayName: 'Asha'))),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? buildDarkTheme() : buildLightTheme(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
              child: NotebookPaper(child: child!)),
          home: Scaffold(
            appBar: AppBar(),
            body: SafeArea(
              child: ScanResultView(
                photo: _jpeg('kalu-2'),
                result: ScanResult(
                  outcome: ScanOutcome.noMatch,
                  round: PickRound(
                    offer: const PickOffer(area: {}, candidates: [], modelId: ''),
                    options: dogs,
                    metres: const {'biscuit': 150, 'sheru': 240, 'chai': 300},
                    place: const ScanPlace(lat: 28.6293, lon: 77.2335),
                    complete: false,
                    someUnread: true,
                  ),
                ),
                onReset: () {},
                onRetry: () async {},
              ),
            ),
          ),
        ),
      ));
      await wait(3500);
      final key = 'SHOT $_phone-$name';
      // ignore: avoid_print
      print('SITE:$key');
      final answer = File('${Directory.systemTemp.path}/site-${key.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_')}');
      for (var i = 0; i < 300 && !answer.existsSync(); i++) {
        await wait(100);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 8)));
}
