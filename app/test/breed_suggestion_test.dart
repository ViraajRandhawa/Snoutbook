import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/features/register/application/register_wizard_controller.dart';

/// The registration-time breed suggestion (F-009), on both sides of the seam:
/// how `/v1/breed` responses become a [BreedSuggestion], and how the wizard
/// treats one once it arrives.
///
/// The invariant worth the most here is negative: **nothing about registering a
/// dog may depend on this working.** Every failure mode a street corner can
/// produce — no service configured, no signal, a cold start, a 500, all photos
/// rejected, a malformed body — has to end in "no suggestion", never in an
/// error the registrant has to deal with.

Uint8List _photo([int n = 1]) => Uint8List.fromList(List.filled(n, 7));

String _body({
  String label = 'indie',
  double confidence = 0.62,
  bool indieOrMix = true,
  int used = 3,
  int rejected = 0,
}) =>
    jsonEncode({
      'breed': {
        'top': [
          {'label': label, 'confidence': confidence},
          {'label': 'hound', 'confidence': 0.2},
        ],
        'indieOrMix': indieOrMix,
        'modelId': 'breed-imagenet-dogclasses-v1',
      },
      'photosUsed': used,
      'photosRejected': rejected,
      'pipelineVersion': 'test',
    });

AiClient _client(
  MockClient http, {
  String baseUrl = 'https://ai.example',
  String? token = 'test-token',
}) =>
    AiClient(
      http,
      EnvConfig(env: AppEnv.dev, aiBaseUrl: baseUrl),
      _StubAuthRepository(token),
    );

void main() {
  group('AiClient.suggestBreed', () {
    test('maps the top label, confidence, and photo counts', () async {
      final client = _client(
        MockClient((_) async => http.Response(_body(used: 4, rejected: 1), 200)),
      );

      final suggestion = await client.suggestBreed([_photo(), _photo()]);

      expect(suggestion, isNotNull);
      expect(suggestion!.label, 'indie');
      expect(suggestion.confidence, 0.62);
      expect(suggestion.indieOrMix, isTrue);
      expect(suggestion.photosUsed, 4);
      expect(suggestion.photosRejected, 1);
    });

    test('sends every photo as a separate `images` part', () async {
      var parts = 0;
      final client = _client(MockClient((request) async {
        // MultipartRequest bodies are opaque to MockClient, so count the
        // per-file content-disposition headers in the encoded body instead.
        parts = 'name="images"'.allMatches(request.body).length;
        return http.Response(_body(), 200);
      }));

      await client.suggestBreed([_photo(), _photo(), _photo()]);

      expect(parts, 3);
    });

    test('an unconfigured build asks nothing and suggests nothing', () async {
      var called = false;
      final client = _client(
        MockClient((_) async {
          called = true;
          return http.Response(_body(), 200);
        }),
        baseUrl: '',
      );

      expect(await client.suggestBreed([_photo()]), isNull);
      expect(called, isFalse);
    });

    test('no photos means no request', () async {
      var called = false;
      final client = _client(MockClient((_) async {
        called = true;
        return http.Response(_body(), 200);
      }));

      expect(await client.suggestBreed(const []), isNull);
      expect(called, isFalse);
    });

    test('a signed-out caller gets null, not an exception', () async {
      final client = _client(
        MockClient((_) async => http.Response(_body(), 200)),
        token: null,
      );

      expect(await client.suggestBreed([_photo()]), isNull);
    });

    test('a network failure is a null suggestion, never a thrown error',
        () async {
      final client = _client(
        MockClient((_) async => throw const _Offline()),
      );

      expect(await client.suggestBreed([_photo()]), isNull);
    });

    test('every photo rejected by the quality gate suggests nothing', () async {
      // The service answers 422 when nothing survived the gate. On a scan that
      // becomes a retake tip; here it is simply an empty optional field —
      // registration is not the moment to argue with someone about their
      // photos.
      final client = _client(
        MockClient((_) async => http.Response(
              jsonEncode({
                'error': {'code': 'NO_DOG_DETECTED', 'message': 'no dog'},
              }),
              422,
            )),
      );

      expect(await client.suggestBreed([_photo()]), isNull);
    });

    test('a 500 suggests nothing', () async {
      final client = _client(MockClient((_) async => http.Response('{}', 500)));

      expect(await client.suggestBreed([_photo()]), isNull);
    });

    test('a malformed body suggests nothing', () async {
      final client = _client(
        MockClient((_) async => http.Response('not json at all', 200)),
      );

      expect(await client.suggestBreed([_photo()]), isNull);
    });

    test('an empty top list suggests nothing rather than a blank label',
        () async {
      final client = _client(
        MockClient((_) async => http.Response(
              jsonEncode({
                'breed': {
                  'top': <Object>[],
                  'indieOrMix': false,
                  'modelId': 'm',
                },
                'photosUsed': 1,
                'photosRejected': 0,
                'pipelineVersion': 'test',
              }),
              200,
            )),
      );

      expect(await client.suggestBreed([_photo()]), isNull);
    });

    test('an omitted breed block suggests nothing', () async {
      // `response_model_exclude_none` drops the block when the breed stage
      // failed — the service never fakes a guess, so neither does the app.
      final client = _client(
        MockClient((_) async => http.Response(
              jsonEncode({
                'photosUsed': 0,
                'photosRejected': 2,
                'pipelineVersion': 'test',
              }),
              200,
            )),
      );

      expect(await client.suggestBreed([_photo()]), isNull);
    });
  });

  group('wizard breed suggestion', () {
    ProviderContainer containerWith(AiClient client) {
      final container = ProviderContainer(
        overrides: [aiClientProvider.overrideWithValue(client)],
      );
      addTearDown(container.dispose);
      container.listen(registerWizardProvider, (_, _) {});
      return container;
    }

    test('pre-fills the breed field from the suggestion', () async {
      final container = containerWith(
        _client(MockClient((_) async => http.Response(_body(), 200))),
      );
      final wizard = container.read(registerWizardProvider.notifier);
      wizard.addBodyPhoto(_photo());

      await wizard.suggestBreed();

      final state = container.read(registerWizardProvider);
      expect(state.breedLabel, 'indie');
      expect(state.breedSuggestion?.label, 'indie');
      expect(state.breedSuggestionLoading, isFalse);
      expect(state.breedChosenByUser, isFalse);
    });

    test('never overwrites a breed the registrant picked themselves', () async {
      final container = containerWith(
        _client(MockClient((_) async => http.Response(_body(), 200))),
      );
      final wizard = container.read(registerWizardProvider.notifier);
      wizard.addBodyPhoto(_photo());
      wizard.setBreedLabel('labrador-retriever');

      await wizard.suggestBreed();

      final state = container.read(registerWizardProvider);
      expect(state.breedLabel, 'labrador-retriever');
      // The suggestion is still recorded — the UI stops captioning the field
      // as "our guess", but the guess itself isn't thrown away.
      expect(state.breedSuggestion?.label, 'indie');
      expect(state.breedChosenByUser, isTrue);
    });

    test('a failed suggestion leaves the field empty and the wizard usable',
        () async {
      final container = containerWith(
        _client(MockClient((_) async => http.Response('{}', 500))),
      );
      final wizard = container.read(registerWizardProvider.notifier);
      wizard.addBodyPhoto(_photo());

      await wizard.suggestBreed();

      final state = container.read(registerWizardProvider);
      expect(state.breedLabel, isNull);
      expect(state.breedSuggestion, isNull);
      expect(state.breedSuggestionLoading, isFalse);
      // The thing that actually matters: the draft is untouched.
      expect(state.bodyPhotos, hasLength(1));
    });

    test('a suggestion is not requested before any photo exists', () async {
      var called = false;
      final container = containerWith(_client(MockClient((_) async {
        called = true;
        return http.Response(_body(), 200);
      })));

      await container.read(registerWizardProvider.notifier).suggestBreed();

      expect(called, isFalse);
    });

    test('only a known label is carried into the draft', () async {
      // A label from a newer service revision must not be written onto a dog
      // this build cannot render or join content for.
      final container = containerWith(
        _client(MockClient(
          (_) async => http.Response(_body(label: 'label-from-the-future'), 200),
        )),
      );
      final wizard = container.read(registerWizardProvider.notifier);
      wizard.addBodyPhoto(_photo());
      wizard.setName('Bruno');

      await wizard.suggestBreed();

      expect(container.read(registerWizardProvider).breedLabel,
          'label-from-the-future');
      expect(container.read(registerWizardProvider).toDraft().details.breedLabel,
          isNull);
    });

    test('an accepted suggestion reaches the draft', () async {
      final container = containerWith(
        _client(MockClient((_) async => http.Response(_body(), 200))),
      );
      final wizard = container.read(registerWizardProvider.notifier);
      wizard.addBodyPhoto(_photo());
      wizard.setName('Bruno');

      await wizard.suggestBreed();

      expect(container.read(registerWizardProvider).toDraft().details.breedLabel,
          'indie');
    });
  });
}

class _Offline implements Exception {
  const _Offline();
}

class _StubAuthRepository implements AuthRepository {
  _StubAuthRepository(this._token);

  final String? _token;

  @override
  Future<String?> idToken({bool forceRefresh = false}) async => _token;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} is not used here');
}
