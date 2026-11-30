import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/env/app_version.dart';

void main() {
  test('kAppVersion is the version in pubspec.yaml', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version:'));
    expect(kAppVersion, line.split(':')[1].trim().split('+').first);
    expect(kAppVersion.length, lessThanOrEqualTo(32));
  });
}
