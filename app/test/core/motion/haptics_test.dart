import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/motion/haptics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<String> platform;
  late List<Object?> notify;

  setUp(() {
    platform = [];
    notify = [];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        platform.add(call.arguments as String);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(Haptics.channel, (call) async {
      expect(call.method, 'notify');
      notify.add(call.arguments);
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(Haptics.channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('selection and impacts use the system feedback types', () async {
    Haptics.selection();
    Haptics.light();
    Haptics.medium();
    Haptics.heavy();
    await pumpEventQueue();
    expect(platform, [
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.heavyImpact',
    ]);
  });

  test('on iOS, notifications go to the Swift channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    Haptics.success();
    Haptics.warning();
    Haptics.error();
    await pumpEventQueue();
    expect(notify, ['success', 'warning', 'error']);
    expect(platform, isEmpty);
  });

  test('on iOS without the channel, notifications fall back to impacts',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    messenger.setMockMethodCallHandler(Haptics.channel, null);
    Haptics.success();
    Haptics.warning();
    await pumpEventQueue();
    expect(platform, [
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.heavyImpact',
    ]);
  });

  test('on Android, notifications are impacts', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    Haptics.success();
    Haptics.warning();
    await pumpEventQueue();
    expect(notify, isEmpty);
    expect(platform, [
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.heavyImpact',
    ]);
  });
}
