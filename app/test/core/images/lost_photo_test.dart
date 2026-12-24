import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:pawid/core/images/lost_photo.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Runs as Android: the default platform in tests.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final jpg =
      Uint8List.fromList(img.encodeJpg(img.Image(width: 64, height: 64)));

  Future<LostDataResponse> kept() async => LostDataResponse(
      file: XFile.fromData(jpg), type: RetrieveType.image);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a photo picked for Add dog comes back, once', () async {
    // Android stops the app with the picker open: the pick never returns.
    addDogPick(() => Completer<void>().future).ignore();
    await pumpEventQueue();
    expect(await readLostPhoto(retrieve: kept), isNotNull);
    expect(await readLostPhoto(retrieve: kept), isNull);
  });

  test('a profile photo or another dog\u2019s photo starts no new dog', () async {
    expect(await readLostPhoto(retrieve: kept), isNull);
  });

  test('a pick that finished leaves no mark, also when it fails', () async {
    expect(await addDogPick(() async => 3), 3);
    await expectLater(
        addDogPick<int>(() async => throw StateError('no access')),
        throwsStateError);
    expect(await readLostPhoto(retrieve: kept), isNull);
  });
}
