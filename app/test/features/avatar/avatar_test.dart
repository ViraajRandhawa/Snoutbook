import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/images/image_pipeline.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/widgets/inset_group.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/comments/report.dart';
import 'package:pawid/data/users/age_confirmation_repository.dart';
import 'package:pawid/data/users/avatar_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/avatar/application/avatar_controller.dart';
import 'package:pawid/features/avatar/presentation/avatar_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _path = '00000000-0000-0000-0000-0000000000a1/0123456789abcdef0123456789abcdef.jpg';
const _me = AppUser(uid: '00000000-0000-0000-0000-0000000000a1', displayName: 'Asha');

final Uint8List _jpeg = img.encodeJpg(img.Image(width: 8, height: 8));

class FakeAvatars implements AvatarRepository {
  final paths = <String, String?>{};
  final uploads = <Uint8List>[];
  final reports = <(String, ReportReason)>[];
  int removes = 0;
  Completer<void>? gate;
  Object? fail;

  Future<void> _wait() async {
    final g = gate;
    if (g != null) await g.future;
    final f = fail;
    if (f != null) {
      fail = null;
      throw f;
    }
  }

  @override
  bool get supported => true;

  @override
  Future<String?> pathOf(String uid) async => paths[uid];

  @override
  Future<String> upload(Uint8List squareJpeg) async {
    uploads.add(squareJpeg);
    await _wait();
    return _path;
  }

  @override
  Future<void> remove() async {
    removes++;
    await _wait();
  }

  @override
  Future<void> report({required String dogId, required ReportReason reason}) async =>
      reports.add((dogId, reason));
}

class _Age implements AgeConfirmationRepository {
  _Age(this.adult);
  bool adult;
  @override
  Future<bool> hasConfirmed(String uid) async => adult;
  @override
  Future<void> confirm(String uid) async => adult = true;
}

ProviderScope _scope(FakeAvatars repo, Widget child,
        {String? google,
        List<String>? fetched,
        AppUser? user = _me,
        Key? key,
        bool adult = true,
        Object? captureFails}) =>
    ProviderScope(
      key: key,
      overrides: [
        ageConfirmationRepositoryProvider.overrideWithValue(_Age(adult)),
        avatarRepositoryProvider.overrideWithValue(repo),
        currentUserProvider.overrideWithValue(user),
        googlePhotoUrlProvider.overrideWithValue(google),
        googlePhotoFetchProvider.overrideWithValue((url) async {
          fetched?.add(url);
          return _jpeg;
        }),
        imageCaptureProvider.overrideWithValue((_) async {
          if (captureFails != null) throw captureFails;
          return _jpeg;
        }),
        avatarMakerProvider.overrideWithValue((b) async => b),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: child),
    );

Future<void> _pumpRow(WidgetTester tester, FakeAvatars repo,
    {String? google, List<String>? fetched}) async {
  await tester.pumpWidget(_scope(
    repo,
    const Scaffold(body: InsetGroup(children: [AvatarRow(user: _me)])),
    google: google,
    fetched: fetched,
  ));
  await tester.pumpAndSettle();
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _choose(WidgetTester tester, String action) async {
  await tester.tap(find.byKey(const Key('settings-photo')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('avatar-$action')));
  await _frames(tester);
}

void main() {
  group('Settings profile photo', () {
    testWidgets('a chosen photo shows at once with a spinner, then stays', (tester) async {
      final repo = FakeAvatars()..gate = Completer();
      await _pumpRow(tester, repo);
      expect(find.text('Add'), findsOneWidget);

      await _choose(tester, 'library');
      expect(find.byKey(const Key('avatar-local')), findsOneWidget);
      expect(find.byKey(const Key('avatar-busy')), findsOneWidget);
      expect(find.text('Saving…'), findsOneWidget);

      repo.gate!.complete();
      await _frames(tester);
      expect(find.byKey(const Key('avatar-busy')), findsNothing);
      expect(find.byKey(const Key('avatar-local')), findsOneWidget);
      expect(find.text('Change'), findsOneWidget);
      expect(repo.uploads, hasLength(1));
    });

    testWidgets('a failed upload puts the old one back, and Retry sends it again',
        (tester) async {
      final repo = FakeAvatars()..fail = const AiClientException('offline');
      await _pumpRow(tester, repo);

      await _choose(tester, 'camera');
      expect(find.byKey(const Key('avatar-local')), findsNothing);
      expect(find.text('Add'), findsOneWidget);
      expect(find.text(kAvatarFailed), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await _frames(tester);
      expect(repo.uploads, hasLength(2));
      expect(find.byKey(const Key('avatar-local')), findsOneWidget);
      expect(find.text('Change'), findsOneWidget);
    });

    testWidgets('camera or photos turned off: says so instead of nothing (sb43)',
        (tester) async {
      for (final (action, code, words) in [
        ('library', 'photo_access_denied', 'can’t see your photos'),
        ('camera', 'camera_access_denied', 'can’t use the camera'),
      ]) {
        await tester.pumpWidget(_scope(
          FakeAvatars(),
          const Scaffold(body: InsetGroup(children: [AvatarRow(user: _me)])),
          key: ValueKey(action),
          captureFails: PlatformException(code: code),
        ));
        await tester.pumpAndSettle();
        await _choose(tester, action);
        expect(tester.takeException(), isNull);
        expect(find.textContaining(words), findsOneWidget);
      }
    });

    testWidgets('a photo the filter refuses is not offered again', (tester) async {
      final repo = FakeAvatars()..fail = const PhotoNotAllowedException();
      await _pumpRow(tester, repo);

      await _choose(tester, 'library');
      expect(find.text(kAvatarRefused), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.byKey(const Key('avatar-local')), findsNothing);
    });

    testWidgets('the Google photo is offered when Google gave one, copied at 512 px',
        (tester) async {
      final repo = FakeAvatars();
      final fetched = <String>[];
      await _pumpRow(tester, repo,
          google: googlePhotoAt512('https://lh3.googleusercontent.com/a/ACg8x=s96-c'),
          fetched: fetched);

      await _choose(tester, 'google');
      expect(fetched, ['https://lh3.googleusercontent.com/a/ACg8x=s512-c']);
      expect(repo.uploads, hasLength(1));
    });

    testWidgets('no Google option without a Google photo', (tester) async {
      await _pumpRow(tester, FakeAvatars());
      await tester.tap(find.byKey(const Key('settings-photo')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('avatar-google')), findsNothing);
      expect(find.byKey(const Key('avatar-remove')), findsNothing);
    });

    testWidgets('remove dims it with a spinner, then it goes', (tester) async {
      final repo = FakeAvatars()
        ..paths[_me.uid] = _path
        ..gate = Completer();
      await _pumpRow(tester, repo);
      expect(find.text('Change'), findsOneWidget);

      await _choose(tester, 'remove');
      expect(find.byKey(const Key('avatar-busy')), findsOneWidget);
      repo.gate!.complete();
      await _frames(tester);
      expect(repo.removes, 1);
      expect(find.byKey(const Key('avatar-busy')), findsNothing);
      expect(find.text('Add'), findsOneWidget);
    });
  });

  group('the one-time prompt', () {
    Future<void> pumpGate(WidgetTester tester, FakeAvatars repo,
        {String? google, AppUser user = _me, Key? key, bool adult = true}) async {
      await tester.pumpWidget(_scope(
        repo,
        const AvatarGate(child: Scaffold(body: SizedBox())),
        google: google,
        user: user,
        key: key,
        adult: adult,
      ));
      await tester.pumpAndSettle();
    }

    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('waits for the 18+ step (the account sheet asks it with '
        'the shell under it)', (tester) async {
      await pumpGate(tester, FakeAvatars(), adult: false);
      expect(find.text('Add a profile photo?'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(avatarPromptKey(_me.uid)), isNull);
    });

    testWidgets('asks once; Not now is never asked again', (tester) async {
      final repo = FakeAvatars();
      await pumpGate(tester, repo, google: 'https://lh3.googleusercontent.com/a/x=s512-c');
      expect(find.text('Add a profile photo?'), findsOneWidget);
      expect(find.byKey(const Key('avatar-prompt-google')), findsOneWidget);
      await tester.tap(find.byKey(const Key('avatar-prompt-later')));
      await tester.pumpAndSettle();
      expect(repo.uploads, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(avatarPromptKey(_me.uid)), isTrue);

      await pumpGate(tester, repo, key: UniqueKey());
      expect(find.text('Add a profile photo?'), findsNothing);
    });

    testWidgets('Choose photo from the prompt sets it', (tester) async {
      final repo = FakeAvatars();
      await pumpGate(tester, repo);
      expect(find.byKey(const Key('avatar-prompt-google')), findsNothing);
      await tester.tap(find.byKey(const Key('avatar-prompt-choose')));
      await tester.pumpAndSettle();
      expect(repo.uploads, hasLength(1));
    });

    testWidgets('not asked with a photo already, nor before a name', (tester) async {
      final repo = FakeAvatars()..paths[_me.uid] = _path;
      await pumpGate(tester, repo);
      expect(find.text('Add a profile photo?'), findsNothing);

      const nameless = AppUser(uid: 'u2', displayName: '');
      await pumpGate(tester, FakeAvatars(), user: nameless, key: UniqueKey());
      expect(find.text('Add a profile photo?'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(avatarPromptKey('u2')), isNull);
    });
  });

  testWidgets("someone else's photo can be reported from a dog's page", (tester) async {
    final repo = FakeAvatars();
    await tester.pumpWidget(_scope(
      repo,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAvatarViewer(context, uid: 'bob', name: 'Bob', dogId: 'd1'),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('avatar-report')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(ReportReason.sexual.label));
    await tester.pumpAndSettle();
    expect(repo.reports, [('d1', ReportReason.sexual)]);
  });

  group('helpers', () {
    test('a Google photo URL asks for 512 px; anything else is refused', () {
      expect(googlePhotoAt512('https://lh3.googleusercontent.com/a/ACg8x=s96-c'),
          'https://lh3.googleusercontent.com/a/ACg8x=s512-c');
      expect(googlePhotoAt512('https://lh3.googleusercontent.com/a/ACg8x'),
          'https://lh3.googleusercontent.com/a/ACg8x=s512-c');
      expect(googlePhotoAt512('http://lh3.googleusercontent.com/a/x'), isNull);
      expect(googlePhotoAt512('https://evil.example/a.jpg'), isNull);
    });

    test('only service-shaped paths become URLs', () {
      expect(avatarUrl(_path, base: 'https://x.supabase.co'),
          'https://x.supabase.co/storage/v1/object/public/avatars/$_path');
      expect(avatarUrl('../dog-photos/x.jpg'), isNull);
    });

    test('makeAvatar cuts the centre square at 512 px', () {
      final photo = img.Image(width: 1200, height: 800);
      final out = img.decodeJpg(makeAvatar(img.encodeJpg(photo)))!;
      expect((out.width, out.height), (512, 512));
      expect(makeAvatar(img.encodeJpg(photo)).length, lessThanOrEqualTo(kMaxAvatarBytes));
      final small = img.decodeJpg(makeAvatar(img.encodeJpg(img.Image(width: 300, height: 400))))!;
      expect((small.width, small.height), (300, 300));
    });
  });
}
