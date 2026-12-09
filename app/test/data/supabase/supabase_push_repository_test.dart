import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
