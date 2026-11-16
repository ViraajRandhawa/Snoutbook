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

  // The 2026-08-01 prod incident: ENV=prod switched Firebase and NOT the AI
  // service, because AI_BASE_URL had no default. Registration wrote a real dog
  // into prod Firestore and every scan then failed with "Something went wrong".
  // A half-switched environment is worse than an unswitched one.
  group('an environment is switched as a whole, or not at all', () {
    test('every env has a non-empty AI service URL', () {
      for (final env in AppEnv.values) {
        final config = EnvConfig(env: env, aiBaseUrl: '');
        // The default is what `fromEnvironment` substitutes for an empty
        // override; assert on the resolver so no env can be added without one.
        expect(
          EnvConfig(env: env, aiBaseUrl: defaultAiBaseUrlFor(env)).aiBaseUrl,
          isNotEmpty,
          reason: '${env.name} has no deployed AI service URL',
        );
        expect(config.env, env);
      }
    });

    test('dev and prod do not share an AI service', () {
      expect(
        defaultAiBaseUrlFor(AppEnv.prod),
        isNot(defaultAiBaseUrlFor(AppEnv.dev)),
      );
    });

    test('the prod AI service belongs to the prod project', () {
      // Catches the copy-paste that would point prod builds at the dev service
      // while everything else looked correct.
      final prodProjectNumber =
          firebaseOptionsFor(AppEnv.prod).messagingSenderId;
      expect(defaultAiBaseUrlFor(AppEnv.prod), contains(prodProjectNumber));

      // Dev runs on Modal since 2026-11-16 (ADR-0024), whose URL carries no
      // project number; what matters is that it never points at prod's.
      expect(defaultAiBaseUrlFor(AppEnv.dev), isNot(contains(prodProjectNumber)));
    });

    test('every default is https', () {
      for (final env in AppEnv.values) {
        expect(defaultAiBaseUrlFor(env), startsWith('https://'));
      }
    });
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
