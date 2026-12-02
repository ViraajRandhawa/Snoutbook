import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/scan/application/pick_note_seen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory phone;
  late PickNoteSeen seen;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    phone = await Directory.systemTemp.createTemp('note');
    addTearDown(() => phone.delete(recursive: true));
    // Not made yet, as on a fresh install.
    final cache = Directory('${phone.path}/cache');
    seen = PickNoteSeen(CacheNoteMark(() async => cache));
  });

  test('seen once saved, per account', () async {
    expect(await seen.by('me'), isFalse);
    await seen.save('me');
    expect(await seen.by('me'), isTrue);
    expect(await seen.by('other'), isFalse);
  });

  test('not seen once the cache folder is gone, as after a restore', () async {
    await seen.save('me');
    await Directory('${phone.path}/cache').delete(recursive: true);
    expect((await SharedPreferences.getInstance()).getBool(pickNoteSeenKey('me')),
        isTrue,
        reason: 'the backup brought this back');
    expect(await seen.by('me'), isFalse);
  });

  test('not seen when the phone has no such folder', () async {
    final broken =
        PickNoteSeen(CacheNoteMark(() async => throw StateError('none')));
    await broken.save('me');
    expect(await broken.by('me'), isFalse);
  });
}
