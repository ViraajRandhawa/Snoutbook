import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

/// Driver for `integration_test/`, used to pull screenshots off the device.
///
/// Only `screenshots_test.dart` calls `takeScreenshot`; every other integration
/// test runs through this driver unaffected.
///
///     flutter drive \
///       --driver=test_driver/integration_test.dart \
///       --target=integration_test/screenshots_test.dart \
///       -d <simulator-id> \
///       --dart-define=ENV=dev --dart-define=AI_BASE_URL=...
Future<void> main() async {
  await integrationDriver(
    onScreenshot: (String name, List<int> bytes, [Map<String, Object?>? args]) async {
      final file = File('../docs/06-operations/store-submission/assets/screenshots/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
      stdout.writeln('screenshot -> ${file.path} (${bytes.length} bytes)');
      return true;
    },
  );
}
