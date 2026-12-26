import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/push/push_repository.dart';
import 'package:pawid/data/supabase/supabase_push_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(SupabasePushRepository.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late sb.SupabaseClient db;
  late List<String> calls;

  setUp(() {
    db = sb.SupabaseClient('https://x.supabase.co', 'anon',
        authOptions: const sb.AuthClientOptions(autoRefreshToken: false));
    calls = [];
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    db.dispose();
  });

  void native(Map<String, Object?> answers) =>
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return answers[call.method];
      });

  test('a topic is a cell row only for the two near kinds', () {
    expect(SupabasePushRepository.cellOf('nearNew_tdr1v'), ('nearNew', 'tdr1v'));
    expect(SupabasePushRepository.cellOf('nearSeen_tdr1v'), ('nearSeen', 'tdr1v'));
    expect(SupabasePushRepository.cellOf('dogScanned_d1'), isNull);
    expect(SupabasePushRepository.cellOf('nearNew_tdr1'), isNull);
    expect(SupabasePushRepository.cellOf('nearNew_TDR1V'), isNull);
  });

  test('signed out, no push row is sent: it would only come back 401 (sb31)',
      () async {
    native({'status': 'authorized', 'token': 'ab12cd34ef'});
    final repo = SupabasePushRepository(db);
    await expectLater(repo.subscribe('nearNew_tdr1v'), throwsA(isA<PushSignedOut>()));
    await expectLater(repo.saveToken('u1', 'ab12cd34ef', dogScanned: true),
        throwsA(isA<PushSignedOut>()));
    expect(calls, isNot(contains('token')), reason: 'not even the token is asked for');
  });

  test('401, permission denied and a bad JWT count as signed out', () {
    bool out(String? code) => SupabasePushRepository.signedOutError(
        sb.PostgrestException(message: 'x', code: code));
    expect(out('42501'), isTrue);
    expect(out('401'), isTrue);
    expect(out('PGRST301'), isTrue);
    expect(out('PGRST303'), isTrue);
    expect(out('23505'), isFalse);
    expect(out(null), isFalse);
  });

  test('permission and token come from the APNs channel', () async {
    native({'status': 'notDetermined', 'request': true, 'token': 'ab12cd34ef'});
    final repo = SupabasePushRepository(db);
    expect(await repo.canAsk(), isTrue);
    expect(await repo.allowed(), isFalse);
    expect(await repo.requestPermission(), isTrue);
    expect(await repo.token(), 'ab12cd34ef');
    expect(calls.first, 'start');
  });

  test('allowed once authorised; no token when the phone gives none', () async {
    native({'status': 'authorized', 'token': null});
    final repo = SupabasePushRepository(db);
    expect(await repo.allowed(), isTrue);
    expect(await repo.canAsk(), isFalse);
    expect(await repo.token(), isNull);
  });

  test('the phone gives no token for a moment: the one from before is used, '
      'until it is unregistered (sb44)', () async {
    native({'token': 'ab12cd34ef'});
    final repo = SupabasePushRepository(db);
    expect(await repo.token(), 'ab12cd34ef');
    native({'token': null});
    expect(await repo.token(), 'ab12cd34ef');
    await repo.deleteToken();
    expect(await repo.token(), isNull);
  });

  test('only "denied" is a no: not asked yet or no answer is none', () async {
    final repo = SupabasePushRepository(db);
    for (final (status, no) in [
      ('denied', true),
      ('notDetermined', false),
      ('authorized', false),
      ('provisional', false),
      ('other', false),
      (null, false),
    ]) {
      native({'status': status});
      expect(await repo.refused(), no, reason: '$status');
    }
    messenger.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: 'x'));
    expect(await repo.refused(), isFalse, reason: 'an error');
    messenger.setMockMethodCallHandler(channel, null);
    expect(await repo.refused(), isFalse, reason: 'no plugin');
  });

  test('taps: the launch tap first, then each one native reports', () async {
    native({'launchTap': {'type': 'nearNew', 'dogId': 'd1'}});
    final repo = SupabasePushRepository(db);
    final got = <Map<String, Object?>>[];
    final sub = repo.taps().listen(got.add);
    await pumpEventQueue();
    await messenger.handlePlatformMessage(
        SupabasePushRepository.channelName,
        const StandardMethodCodec().encodeMethodCall(
            const MethodCall('tap', {'type': 'dogScanned', 'dogId': 'd2'})),
        (_) {});
    await pumpEventQueue();
    expect(got.map((m) => m['dogId']), ['d1', 'd2']);
    await sub.cancel();
  });

  test('no plugin (Android, tests): nothing throws', () async {
    final repo = SupabasePushRepository(db);
    expect(await repo.allowed(), isFalse);
    expect(await repo.token(), isNull);
    await repo.deleteToken();
  });
}
