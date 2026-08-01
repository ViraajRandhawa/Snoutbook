import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/env/app_env.dart';

/// The one thing that must never regress about the ENV switch: which *project*
/// a build writes to.
///
/// Before 2026-08-01 `main.dart` hard-wired the dev Firebase options, so
/// `--dart-define=ENV=prod` changed the AI service URL and nothing else — a
/// signed App Store build would have put real users' dogs in `pawid-app-dev2`.
/// These assertions are cheap and they fail loudly if anyone re-hard-wires it.
void main() {
  test('prod builds resolve to the prod Firebase project', () {
    expect(firebaseOptionsFor(AppEnv.prod).projectId, 'pawid-app-prod2');
  });

  test('dev builds resolve to the dev Firebase project', () {
    expect(firebaseOptionsFor(AppEnv.dev).projectId, 'pawid-app-dev2');
  });

  test('the two projects are actually different', () {
    // Guards the copy-paste failure: a prod options file duplicated from dev
    // and never edited passes every other check in this file individually.
    expect(
      firebaseOptionsFor(AppEnv.prod).projectId,
      isNot(firebaseOptionsFor(AppEnv.dev).projectId),
    );
    expect(
      firebaseOptionsFor(AppEnv.prod).appId,
      isNot(firebaseOptionsFor(AppEnv.dev).appId),
    );
    expect(
      firebaseOptionsFor(AppEnv.prod).apiKey,
      isNot(firebaseOptionsFor(AppEnv.dev).apiKey),
    );
  });

  test('an unrecognised ENV fails safe toward dev, never toward prod', () {
    // `EnvConfig.fromEnvironment` reads a compile-time define that a test
    // cannot set, so the resolution rule itself is what gets pinned here.
    expect(AppEnv.fromName(''), AppEnv.dev);
    expect(AppEnv.fromName('production'), AppEnv.dev);
    expect(AppEnv.fromName('PROD'), AppEnv.dev);
    expect(AppEnv.fromName('prod'), AppEnv.prod);
  });
}
