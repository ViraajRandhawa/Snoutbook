import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/env/app_env.dart';

// The env switch is the non-Firebase half of F001-T2. These tests need no
// Firebase — they exercise the fail-safe resolution logic (never default to
// prod) that guards which project a build points at.

void main() {
  group('AppEnv.fromName', () {
    test('maps the known env names', () {
      expect(AppEnv.fromName('dev'), AppEnv.dev);
      expect(AppEnv.fromName('prod'), AppEnv.prod);
    });

    test('unknown or empty ENV fails safe to dev, never prod', () {
      expect(AppEnv.fromName(''), AppEnv.dev);
      expect(AppEnv.fromName('staging'), AppEnv.dev);
      expect(AppEnv.fromName('PROD'), AppEnv.dev); // case-sensitive by design
    });

    test('isProd is true only for prod', () {
      expect(AppEnv.prod.isProd, isTrue);
      expect(AppEnv.dev.isProd, isFalse);
    });
  });

  group('EnvConfig.fromEnvironment', () {
    test('defaults to dev with no --dart-define supplied', () {
      // `flutter test` runs with no ENV define, so this pins the safe default.
      final config = EnvConfig.fromEnvironment();
      expect(config.env, AppEnv.dev);
    });

    // This assertion used to read `expect(config.aiBaseUrl, isEmpty)` — it
    // pinned BUG-033 as though it were the specification. An empty base URL is
    // not a neutral default, it is a build that cannot scan: on 2026-08-01 a
    // prod build registered a real dog into prod Firestore and then failed
    // every scan with "Something went wrong", because ENV switched Firebase
    // while AI_BASE_URL stayed unset. A resolved environment is now total.
    test('a build always has an AI service to talk to', () {
      expect(EnvConfig.fromEnvironment().aiBaseUrl, isNotEmpty);
    });
  });
}
