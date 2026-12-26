// Usernames in the app (sb39): the picker's live check (free, taken,
// invalid, offline, slow), the pick/change sheet, the one-time ask after
// sign-in, the username step in the name sheet, and the "not picked yet"
// state on You. Display names in Gurmukhi and Devanagari sit next to ASCII
// usernames throughout.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/images/image_pipeline.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/board/board_repository.dart';
import 'package:pawid/data/users/age_confirmation_repository.dart';
import 'package:pawid/data/users/avatar_repository.dart';
import 'package:pawid/data/users/username_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/avatar/application/avatar_controller.dart';
import 'package:pawid/features/avatar/presentation/avatar_sheet.dart';
import 'package:pawid/features/settings/presentation/settings_screen.dart';
import 'package:pawid/features/shell/application/display_name.dart';
import 'package:pawid/features/shell/application/one_question.dart';
import 'package:pawid/features/shell/presentation/name_sheet.dart';
import 'package:pawid/features/username/application/usernames.dart';
import 'package:pawid/features/username/presentation/my_username_line.dart';
import 'package:pawid/features/username/presentation/username_field.dart';
import 'package:pawid/features/username/presentation/username_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/fake_board_repository.dart';
import '../../fakes/fake_username_repository.dart';
import '../../fakes/bad_names.dart';
import '../../fakes/small_phone.dart';
import '../../fakes/spoken.dart';

const _asha = AppUser(uid: 'me', displayName: 'Asha Kaur');
const _gurpreet = AppUser(uid: 'me', displayName: 'ਗੁਰਪ੍ਰੀਤ ਕੌਰ');

Widget _host(FakeUsernameRepository repo, Widget child,
        {AppUser? user = _asha, DisplayNames? names, _Age? age}) =>
    ProviderScope(
      overrides: [
        boardRepositoryProvider.overrideWithValue(FakeBoardRepository()),
        usernameRepositoryProvider.overrideWithValue(repo),
        ageConfirmationRepositoryProvider.overrideWithValue(age ?? _Age(true)),
        currentUserProvider.overrideWithValue(user),
        if (names != null) displayNamesProvider.overrideWithValue(names),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: Scaffold(body: child)),
    );

class _Age implements AgeConfirmationRepository {
  _Age(this.adult);
  bool adult;
  @override
  Future<bool> hasConfirmed(String uid) async => adult;
  @override
  Future<void> confirm(String uid) async => adult = true;
}

/// Lets the field's pause pass and the (fake) server answer.
Future<void> _settleCheck(WidgetTester tester) async {
  await tester.pump(kUsernameCheckDelay);
  await tester.pump();
  await tester.pump();
}

Finder get _field => find.byKey(const Key('username-field'));

/// Nobody has a photo; the answer takes [wait], an upload until [uploaded].
class _NoPhotoYet extends Fake implements AvatarRepository {
  _NoPhotoYet([this.wait = Duration.zero]);
  final Duration wait;
  final uploaded = Completer<String>();
  @override
  Future<String> upload(Uint8List squareJpeg) => uploaded.future;
  @override
  bool get supported => true;
  @override
  Future<String?> pathOf(String uid) => Future.delayed(wait, () => null);
}

class _Names extends Fake implements DisplayNames {
  final saved = <String>[];

  /// Saves that fail (offline) before one goes through.
  int fails = 0;

  /// What the launch check finds.
  NameStatus status = NameStatus.named;

  @override
  Future<NameStatus> check(AppUser user) async => status;

  @override
  Future<void> save(String uid, String name) async {
    if (fails > 0) {
      fails--;
      throw TimeoutException('offline');
    }
    saved.add(name);
  }
}

void main() {
  group('rules', () {
    test('suggestions come from the display name, ASCII only', () {
      expect(suggestUsername('Asha Kaur'), 'asha_kaur');
      expect(suggestUsername('  Priya   K.  '), 'priya_k');
      expect(suggestUsername('42 Ravi'), 'ravi');
      expect(suggestUsername('Ananya Krishnamurthy Iyer'), 'ananya_krishnamurthy');
      expect(suggestUsername('Ananya Krishnamurth Iyer'), 'ananya_krishnamurth');
      // No ASCII letters to go on: no suggestion rather than a made-up one.
      expect(suggestUsername('ਗੁਰਪ੍ਰੀਤ ਕੌਰ'), '');
      expect(suggestUsername('गुरप्रीत'), '');
      expect(suggestUsername('गुरप्रीत Kaur'), 'kaur');
      expect(suggestUsername('Zoë'), '');
      expect(suggestUsername(null), '');
      expect(suggestUsername('Al'), '');
      for (final s in ['Asha Kaur', '  Priya   K.  ', '42 Ravi', 'a_._b.c']) {
        final u = suggestUsername(s);
        expect(u.isEmpty || usernameShapeHint(u) == null, isTrue, reason: s);
      }
    });

    test('shape hints match the server rules', () {
      expect(usernameShapeHint(''), isNull);
      expect(usernameShapeHint('asha'), isNull);
      expect(usernameShapeHint('a.b_c9'), isNull);
      expect(usernameShapeHint('as'), 'At least 3 characters.');
      expect(usernameShapeHint('a' * 21), 'At most 20 characters.');
      expect(usernameShapeHint('1asha'), 'Start with a letter.');
      expect(usernameShapeHint('_asha'), 'Start with a letter.');
      expect(usernameShapeHint('as..ha'), 'No two dots in a row.');
      expect(usernameShapeHint('asha.'), "It can't end with a dot.");
      expect(usernameShapeHint('asha k'), 'Use only a–z, 0–9, _ and .');
      expect(usernameShapeHint('Karan'), 'Use only a–z, 0–9, _ and .');
    });
  });

  group('UsernameField', () {
    late TextEditingController c;
    String? ready;
    setUp(() {
      c = TextEditingController();
      ready = 'unset';
    });
    tearDown(() => c.dispose());

    Widget field(FakeUsernameRepository repo) => _host(
          repo,
          UsernameField(controller: c, onReady: (v) => ready = v),
        );

    testWidgets('the example is whole at the largest text (sb52)',
        (tester) async {
      smallPhoneLargestText(tester);
      await tester.pumpWidget(field(FakeUsernameRepository()));
      await tester.tap(_field);
      await tester.pumpAndSettle();
      expectWhole(tester, 'e.g. priya_k');
    });

    testWidgets('a typed name leaves no empty line under it at the largest '
        'text (sb52)', (tester) async {
      smallPhoneLargestText(tester);
      await tester.pumpWidget(field(FakeUsernameRepository()));
      await tester.enterText(_field, 'asha');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final name = tester.getRect(find.byType(EditableText));
      final under = tester.getRect(find.text('Free to use.'));
      expect(under.top - name.bottom, lessThan(name.height / 2));
    });

    testWidgets('the example looks like an example, not like a name (sb52)',
        (tester) async {
      await tester.pumpWidget(field(FakeUsernameRepository()));
      await tester.tap(_field);
      await tester.pumpAndSettle();
      final example = tester.renderObject<RenderParagraph>(find.descendant(
          of: find.text('e.g. priya_k'), matching: find.byType(RichText)));
      final typed = tester.widget<EditableText>(find.byType(EditableText));
      expect(example.text.style?.color, isNot(typed.style.color));
      expect(example.text.style?.fontSize, typed.style.fontSize);
    });

    testWidgets('a free name is checked once typing stops, then ticked',
        (tester) async {
      final repo = FakeUsernameRepository();
      await tester.pumpWidget(field(repo));
      await tester.enterText(_field, 'asha_k');
      await tester.pump(const Duration(milliseconds: 200));
      expect(repo.statusAsked, isEmpty);
      await _settleCheck(tester);
      expect(repo.statusAsked, ['asha_k']);
      expect(find.byKey(const Key('username-free')), findsOneWidget);
      expect(find.text('Free to use.'), findsOneWidget);
      expect(ready, 'asha_k');
    });

    testWidgets('a taken name says so and is not ready', (tester) async {
      final repo = FakeUsernameRepository(taken: {'asha'});
      await tester.pumpWidget(field(repo));
      await tester.enterText(_field, 'asha');
      await _settleCheck(tester);
      expect(find.text('Someone already has that one.'), findsOneWidget);
      expect(find.byKey(const Key('username-free')), findsNothing);
      expect(ready, isNull);
    });

    testWidgets('a reserved or abusive name gets one plain answer',
        (tester) async {
      final repo = FakeUsernameRepository(reserved: {'admin'});
      await tester.pumpWidget(field(repo));
      await tester.enterText(_field, 'admin');
      await _settleCheck(tester);
      expect(find.text("That one can't be used. Try another."), findsOneWidget);
      expect(ready, isNull);
    });

    testWidgets('a malformed name is explained without asking the server',
        (tester) async {
      final repo = FakeUsernameRepository();
      await tester.pumpWidget(field(repo));
      for (final (typed, says) in [
        ('as', 'At least 3 characters.'),
        ('9lives', 'Start with a letter.'),
        ('as..ha', 'No two dots in a row.'),
        ('asha.', "It can't end with a dot."),
      ]) {
        await tester.enterText(_field, typed);
        await _settleCheck(tester);
        expect(find.text(says), findsOneWidget, reason: typed);
        expect(ready, isNull);
      }
      expect(repo.statusAsked, isEmpty);
    });

    testWidgets('capitals are lowered; spaces, look-alikes and other scripts '
        'never get in', (tester) async {
      await tester.pumpWidget(field(FakeUsernameRepository()));
      await tester.enterText(_field, 'Asha K!');
      expect(c.text, 'ashak');
      await tester.enterText(_field, 'Karan'); // Kelvin sign, not K
      expect(c.text, 'aran');
      await tester.enterText(_field, 'ਗੁਰਪ੍ਰੀਤ');
      expect(c.text, '');
      await tester.enterText(_field, 'a' * 30);
      expect(c.text.length, kMaxUsernameLength);
      await _settleCheck(tester);
    });

    testWidgets('offline: says it could not check, and is not ready',
        (tester) async {
      final repo = FakeUsernameRepository()..offline = true;
      await tester.pumpWidget(field(repo));
      await tester.enterText(_field, 'asha');
      await _settleCheck(tester);
      expect(find.text("Couldn't check. Check your connection."), findsOneWidget);
      expect(ready, isNull);
      // Back online: the same text is checked again on the next touch.
      repo.offline = false;
      tester.widget<TextField>(_field).controller!.selection =
          const TextSelection.collapsed(offset: 2);
      await _settleCheck(tester);
      expect(ready, 'asha');
    });

    testWidgets('slow: shows Checking…, and a late answer for an old name is '
        'ignored', (tester) async {
      final repo = FakeUsernameRepository(taken: {'asha'})
        ..delay = const Duration(seconds: 2);
      await tester.pumpWidget(field(repo));
      await tester.enterText(_field, 'asha');
      await tester.pump(kUsernameCheckDelay);
      await tester.pump();
      expect(find.text('Checking…'), findsOneWidget);
      // Typed on before the answer for "asha" came back.
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(_field, 'asha_k');
      await tester.pump(const Duration(seconds: 2)); // "asha" (taken) answers
      expect(find.text('Someone already has that one.'), findsNothing);
      expect(find.text('Checking…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('Free to use.'), findsOneWidget);
      expect(ready, 'asha_k');
      expect(repo.statusAsked, ['asha', 'asha_k']);
    });
  });

  group('UsernameSheet', () {
    Future<void> open(WidgetTester tester, FakeUsernameRepository repo,
        {String prefill = '', MyUsername? current, bool optional = false}) async {
      await tester.pumpWidget(_host(
        repo,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showUsernameSheet(context,
                uid: 'me', prefill: prefill, current: current, optional: optional),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await _settleCheck(tester);
      await tester.pumpAndSettle();
    }

    Finder save() => find.byKey(const Key('username-sheet-save'));
    bool saveEnabled(WidgetTester tester) =>
        tester.widget<FilledButton>(save()).onPressed != null;

    testWidgets('picks the suggested name', (tester) async {
      final repo = FakeUsernameRepository();
      await open(tester, repo, prefill: 'asha_kaur', optional: true);
      expect(find.text(kUsernameSheetTitle), findsOneWidget);
      expect(find.byKey(const Key('username-sheet-later')), findsOneWidget);
      expect(saveEnabled(tester), isTrue);
      await tester.tap(save());
      await tester.pumpAndSettle();
      expect(repo.claimed, ['asha_kaur']);
      expect(find.text(kUsernameSheetTitle), findsNothing);
    });

    for (final (name, words) in [
      ('asha_kaur', 'Free to use.'),
      ('asha', 'Someone already has that one.'),
    ]) {
      testWidgets('"$words" is announced (sb52)', (tester) async {
        final semantics = tester.ensureSemantics();
        await open(tester, FakeUsernameRepository(taken: {'asha'}),
            prefill: name);
        expect(find.text(words), findsOneWidget);
        expect(announced(tester), [words]);
        semantics.dispose();
      });
    }

    testWidgets('the title is a heading, read before the note (sb52)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester, FakeUsernameRepository(), prefill: 'asha_kaur');
      expect(headings(tester), [kUsernameSheetTitle]);
      expect(spoken(tester),
          containsAllInOrder([kUsernameSheetTitle, kUsernameSheetNote]));
      semantics.dispose();
    });

    testWidgets('Save waits for a free name', (tester) async {
      final repo = FakeUsernameRepository(taken: {'asha'});
      await open(tester, repo, prefill: 'asha');
      expect(find.text('Someone already has that one.'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);
      await tester.enterText(_field, 'asha2');
      await _settleCheck(tester);
      expect(saveEnabled(tester), isTrue);
    });

    testWidgets('taken between the check and Save: says so, stays open',
        (tester) async {
      final repo = FakeUsernameRepository()..claimAnswer = UsernameStatus.taken;
      await open(tester, repo, prefill: 'asha');
      await tester.tap(save());
      await tester.pumpAndSettle();
      expect(find.text('Someone already has that one.'), findsOneWidget);
      expect(find.text(kUsernameSheetTitle), findsOneWidget);
      expect(saveEnabled(tester), isFalse);
    });

    testWidgets('offline at Save: says so, keeps the name', (tester) async {
      final repo = FakeUsernameRepository();
      await open(tester, repo, prefill: 'asha');
      repo.offline = true;
      await tester.tap(save());
      await tester.pumpAndSettle();
      expect(find.text("Couldn't save. Check your connection and try again."),
          findsOneWidget);
      expect(find.text(kUsernameSheetTitle), findsOneWidget);
      expect(repo.claimed, isEmpty);
    });

    testWidgets('a change within 30 days is not offered', (tester) async {
      final at = DateTime.now().subtract(const Duration(days: 10));
      final repo = FakeUsernameRepository(names: {'me': 'asha'}, setAt: at);
      await open(tester, repo, current: MyUsername('asha', at));
      expect(find.text('Change your username'), findsOneWidget);
      expect(
          find.text('You can change it again on '
              '${shortDate(at.add(const Duration(days: 30)))}.'),
          findsOneWidget);
      expect(tester.widget<TextField>(_field).enabled, isFalse);
      expect(saveEnabled(tester), isFalse);
    });

    testWidgets('a change after 30 days frees the old name', (tester) async {
      final at = DateTime.now().subtract(const Duration(days: 31));
      final repo = FakeUsernameRepository(names: {'me': 'asha'}, setAt: at);
      await open(tester, repo, current: MyUsername('asha', at));
      expect(find.textContaining('Your old one becomes free'), findsOneWidget);
      await tester.enterText(_field, 'asha_k');
      await _settleCheck(tester);
      await tester.tap(save());
      await tester.pumpAndSettle();
      expect(repo.names['me'], 'asha_k');
    });
  });

  // Seen on a simulator (sb51): right after signing up, "Pick a username"
  // opened over "Add a profile photo?".
  group('the first questions take turns', () {
    final photo = find.byKey(const Key('avatar-prompt-later'));
    final username = find.byKey(const Key('username-sheet-later'));

    Future<void> settle(WidgetTester tester) async {
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await _settleCheck(tester);
      await tester.pumpAndSettle();
    }

    Future<void> pumpBoth(WidgetTester tester, _NoPhotoYet avatars,
        {FakeUsernameRepository? usernames, Future<Uint8List?> Function()? pick}) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(ProviderScope(
        overrides: [
          boardRepositoryProvider.overrideWithValue(FakeBoardRepository()),
          usernameRepositoryProvider.overrideWithValue(usernames ?? FakeUsernameRepository()),
          avatarRepositoryProvider.overrideWithValue(avatars),
          googlePhotoUrlProvider.overrideWithValue(null),
          imageCaptureProvider.overrideWithValue((_) async => pick?.call()),
          avatarMakerProvider.overrideWithValue((b) async => b),
          ageConfirmationRepositoryProvider.overrideWithValue(_Age(true)),
          currentUserProvider.overrideWithValue(_asha),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const AvatarGate(child: UsernameGate(child: Scaffold(body: Text('home')))),
        ),
      ));
      await settle(tester);
    }

    for (final wait in [Duration.zero, const Duration(seconds: 1)]) {
      testWidgets('one at a time, the photo ready after ${wait.inSeconds} s', (tester) async {
        await pumpBoth(tester, _NoPhotoYet(wait));
        final photoFirst = photo.evaluate().isNotEmpty;
        final (one, other) = photoFirst ? (photo, username) : (username, photo);
        expect(one, findsOneWidget);
        expect(other, findsNothing, reason: 'one question over the other');
        // Closed now, the app asks the other one on its next launch.
        final prefs = await SharedPreferences.getInstance();
        final asked = [avatarPromptKey('me'), usernameAskedKey('me')];
        expect(asked.map(prefs.getBool), photoFirst ? [true, null] : [null, true],
            reason: 'marked as asked before anyone saw it');
        await tester.tap(one);
        await settle(tester);
        expect(one, findsNothing);
        expect(other, findsOneWidget, reason: 'the second one comes after');
        expect(asked.map(prefs.getBool), [true, true]);
        await tester.tap(other);
        await settle(tester);
        expect(other, findsNothing);
      });
    }

    testWidgets('the next one waits for the photo to be picked, not for its '
        'upload', (tester) async {
      final avatars = _NoPhotoYet();
      final picked = Completer<Uint8List?>();
      await pumpBoth(tester, avatars,
          usernames: FakeUsernameRepository()..delay = const Duration(milliseconds: 500),
          pick: () => picked.future);
      await tester.tap(find.byKey(const Key('avatar-prompt-choose')));
      await settle(tester);
      expect(photo, findsNothing);
      expect(username, findsNothing, reason: 'the photo picker is open');
      picked.complete(Uint8List(1));
      await settle(tester);
      expect(username, findsOneWidget, reason: 'held back by the upload');
      avatars.uploaded.complete('me/a.jpg');
      await settle(tester);
    });

    testWidgets('a photo that could not be picked says so before the next one', (tester) async {
      await pumpBoth(tester, _NoPhotoYet(),
          usernames: FakeUsernameRepository()..delay = const Duration(milliseconds: 500),
          pick: () => throw PlatformException(code: 'photo_access_denied'));
      await tester.tap(find.byKey(const Key('avatar-prompt-choose')));
      await settle(tester);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(username, findsNothing, reason: 'over the message');
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(find.byType(SnackBar), findsNothing);
      expect(username, findsOneWidget);
    });

    /// [host] with another question open, until the returned one completes.
    Future<Completer<void>> hold(WidgetTester tester, Widget host) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(host);
      final open = Completer<void>();
      final turns = ProviderScope.containerOf(tester.element(find.text('home')))
          .read(oneQuestionProvider);
      unawaited(turns.ask(() => open.future));
      return open;
    }

    for (final (what, gate, title, name) in [
      ('name', const NameGate(child: Text('home')), kNameSheetTitle, ''),
      ('username', const UsernameGate(child: Text('home')), kUsernameSheetTitle, 'Asha Kaur'),
    ]) {
      testWidgets('the $what question goes to who is signed in when its turn '
          'comes, once', (tester) async {
        final names = _Names()..status = NameStatus.missing;
        Widget host(String? uid) => _host(FakeUsernameRepository(), gate,
            user: uid == null ? null : AppUser(uid: uid, displayName: name), names: names);
        final open = await hold(tester, host(null));
        for (final uid in ['me', 'other', 'me']) {
          await tester.pumpWidget(host(uid));
          await tester.pumpAndSettle();
        }
        expect(find.text(title), findsNothing);
        open.complete();
        await settle(tester);
        expect(find.text(title), findsOneWidget);
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await settle(tester);
        expect(find.text(title), findsNothing, reason: 'asked twice');
      });
    }

    testWidgets('someone who signs in while the last person\'s name question '
        'waits is asked too', (tester) async {
      final names = _Names()..status = NameStatus.missing;
      Widget host(AppUser? user) => _host(FakeUsernameRepository(),
          const NameGate(child: Text('home')),
          user: user, names: names);
      final open = await hold(tester, host(null));
      for (final uid in ['last', 'me']) {
        await tester.pumpWidget(host(AppUser(uid: uid, displayName: '')));
        await tester.pumpAndSettle();
      }
      expect(find.text(kNameSheetTitle), findsNothing);
      open.complete();
      await tester.pumpAndSettle();
      expect(find.text(kNameSheetTitle), findsOneWidget);
    });

    testWidgets('a name changed while the username question waits is the one '
        'it suggests', (tester) async {
      Widget host(AppUser? user) => _host(FakeUsernameRepository(),
          const UsernameGate(child: Text('home')), user: user);
      final open = await hold(tester, host(null));
      for (final name in ['Asha Kaur', 'Ash']) {
        await tester.pumpWidget(host(AppUser(uid: 'me', displayName: name)));
        await tester.pumpAndSettle();
      }
      open.complete();
      await settle(tester);
      expect(tester.widget<TextField>(_field).controller!.text, 'ash');
    });
  });

  group('UsernameGate', () {
    /// A fresh launch: a new tree, and (unless [keepPrefs]) a fresh install.
    Future<void> gate(WidgetTester tester, FakeUsernameRepository repo,
        {AppUser? user = _asha, bool keepPrefs = false}) async {
      if (!keepPrefs) SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
          _host(repo, const UsernameGate(child: Text('home')), user: user));
      await tester.pumpAndSettle();
      await _settleCheck(tester);
      await tester.pumpAndSettle();
    }

    testWidgets('asks once, with a suggestion from the name, and "Not now" '
        'is the end of it', (tester) async {
      final repo = FakeUsernameRepository();
      await gate(tester, repo);
      expect(find.text(kUsernameSheetTitle), findsOneWidget);
      expect(tester.widget<TextField>(_field).controller!.text, 'asha_kaur');
      await tester.tap(find.byKey(const Key('username-sheet-later')));
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(usernameAskedKey('me')), isTrue);

      await gate(tester, repo, keepPrefs: true); // next launch
      expect(find.text(kUsernameSheetTitle), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('waits for the 18+ step: signing in from the account sheet '
        'asks the age first (sb40)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final age = _Age(false);
      await tester.pumpWidget(_host(FakeUsernameRepository(),
          const UsernameGate(child: Text('home')), age: age));
      await tester.pumpAndSettle();
      await _settleCheck(tester);
      await tester.pumpAndSettle();
      expect(find.text(kUsernameSheetTitle), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(usernameAskedKey('me')), isNull);

      await age.confirm('me'); // what AgeGateScreen does
      ProviderScope.containerOf(tester.element(find.text('home')))
          .invalidate(ageConfirmedProvider('me'));
      await tester.pumpAndSettle();
      await _settleCheck(tester);
      await tester.pumpAndSettle();
      expect(find.text(kUsernameSheetTitle), findsOneWidget);
    });

    testWidgets('the name sheet waits for the 18+ step too: an Apple '
        'sign-in with no name (General, after sb40)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final age = _Age(false);
      final names = _Names()..status = NameStatus.missing;
      await tester.pumpWidget(_host(FakeUsernameRepository(),
          const NameGate(child: Text('home')),
          user: const AppUser(uid: 'me', displayName: ''),
          names: names,
          age: age));
      await tester.pumpAndSettle();
      expect(find.text(kNameSheetTitle), findsNothing);

      await age.confirm('me');
      ProviderScope.containerOf(tester.element(find.text('home')))
          .invalidate(ageConfirmedProvider('me'));
      await tester.pumpAndSettle();
      expect(find.text(kNameSheetTitle), findsOneWidget);
      final semantics = tester.ensureSemantics();
      await tester.pump();
      expect(headings(tester), [kNameSheetTitle]);
      semantics.dispose();
    });

    testWidgets('a name in Gurmukhi gets an empty field, not a made-up '
        'username', (tester) async {
      await gate(tester, FakeUsernameRepository(), user: _gurpreet);
      expect(find.text(kUsernameSheetTitle), findsOneWidget);
      expect(tester.widget<TextField>(_field).controller!.text, '');
    });

    testWidgets('does not ask someone who has one, or nobody, or on Firebase',
        (tester) async {
      await gate(tester, FakeUsernameRepository(names: {'me': 'asha'}));
      expect(find.text(kUsernameSheetTitle), findsNothing);
      await gate(tester, FakeUsernameRepository(), user: null);
      expect(find.text(kUsernameSheetTitle), findsNothing);
      await gate(tester, FakeUsernameRepository(supported: false));
      expect(find.text(kUsernameSheetTitle), findsNothing);
      // Someone without a name picks it in the name sheet instead.
      await gate(tester, FakeUsernameRepository(),
          user: const AppUser(uid: 'me', displayName: ''));
      expect(find.text(kUsernameSheetTitle), findsNothing);
      // An Apple or Google name the server refused: the profile has none, and
      // the name sheet (open at the same time) asks for both. One sheet only.
      await gate(tester, FakeUsernameRepository()..named = false);
      expect(find.text(kUsernameSheetTitle), findsNothing);
    });

    testWidgets('offline: asks on a later launch instead', (tester) async {
      final repo = FakeUsernameRepository()..offline = true;
      await gate(tester, repo);
      expect(find.text(kUsernameSheetTitle), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(usernameAskedKey('me')), isNull);
      repo.offline = false;
      await gate(tester, repo, keepPrefs: true);
      expect(find.text(kUsernameSheetTitle), findsOneWidget);
    });
  });

  group('name sheet', () {
    Future<_Names> open(WidgetTester tester, FakeUsernameRepository repo) async {
      final names = _Names();
      await tester.pumpWidget(_host(
        repo,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showNameSheet(context, uid: 'me', askUsername: true),
            child: const Text('open'),
          ),
        ),
        user: const AppUser(uid: 'me', displayName: ''),
        names: names,
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return names;
    }

    final nameField = find.byKey(const Key('name-sheet-field'));
    final save = find.byKey(const Key('name-sheet-save'));

    testWidgets('both fields say what they are for, also once filled in',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester, FakeUsernameRepository());
      expect(badNames(tester), isEmpty);
      await tester.enterText(nameField, 'Asha Kaur');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(badNames(tester), isEmpty);
      semantics.dispose();
    });

    testWidgets('a new person picks name and username in one step; the '
        'username follows the name until they edit it', (tester) async {
      final repo = FakeUsernameRepository();
      final names = await open(tester, repo);
      expect(_field, findsOneWidget);
      await tester.enterText(nameField, 'Asha Kaur');
      await tester.pump();
      expect(tester.widget<TextField>(_field).controller!.text, 'asha_kaur');
      await tester.enterText(_field, 'ashak');
      await tester.enterText(nameField, 'Asha K');
      await tester.pump();
      expect(tester.widget<TextField>(_field).controller!.text, 'ashak');
      await _settleCheck(tester);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repo.claimed, ['ashak']);
      expect(names.saved, ['Asha K']);
    });

    testWidgets('a name save that fails after the username is claimed: the '
        'retry saves the name and never claims again', (tester) async {
      final repo = FakeUsernameRepository();
      final names = await open(tester, repo)
        ..fails = 1;
      await tester.enterText(nameField, 'Asha Kaur');
      await _settleCheck(tester);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repo.claimed, ['asha_kaur']);
      expect(names.saved, isEmpty);
      expect(_field, findsNothing); // the username is set; no field to follow the name
      await tester.enterText(nameField, 'Asha K');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repo.claimed, ['asha_kaur']);
      expect(repo.names['me'], 'asha_kaur');
      expect(names.saved, ['Asha K']);
    });

    testWidgets('no username, or no connection for it: the name saves alone',
        (tester) async {
      var repo = FakeUsernameRepository();
      var names = await open(tester, repo);
      await tester.enterText(nameField, 'ਗੁਰਪ੍ਰੀਤ ਕੌਰ'); // no suggestion
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repo.claimed, isEmpty);
      expect(names.saved, ['ਗੁਰਪ੍ਰੀਤ ਕੌਰ']);

      await tester.pumpWidget(const SizedBox());
      repo = FakeUsernameRepository();
      names = await open(tester, repo);
      repo.offline = true;
      await tester.enterText(nameField, 'Asha Kaur');
      await _settleCheck(tester);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repo.claimed, isEmpty);
      expect(names.saved, ['Asha Kaur']);
    });

    testWidgets('a Gurmukhi name with an ASCII username', (tester) async {
      final repo = FakeUsernameRepository();
      final names = await open(tester, repo);
      await tester.enterText(nameField, 'ਗੁਰਪ੍ਰੀਤ ਕੌਰ');
      await tester.pump();
      expect(tester.widget<TextField>(_field).controller!.text, '');
      // Save never waits on the username.
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      await tester.enterText(_field, 'gurpreet');
      await _settleCheck(tester);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repo.names['me'], 'gurpreet');
      expect(names.saved, ['ਗੁਰਪ੍ਰੀਤ ਕੌਰ']);
    });

    testWidgets('a username taken at Save keeps the sheet and the name unsaved',
        (tester) async {
      final repo = FakeUsernameRepository()..claimAnswer = UsernameStatus.taken;
      final names = await open(tester, repo);
      await tester.enterText(nameField, 'Asha Kaur');
      await _settleCheck(tester);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Someone already has that one.'), findsOneWidget);
      expect(names.saved, isEmpty);
    });

    testWidgets('someone who has a username sees only the name field',
        (tester) async {
      await open(tester, FakeUsernameRepository(names: {'me': 'asha'}));
      expect(nameField, findsOneWidget);
      expect(_field, findsNothing);
    });
  });

  group('not picked yet', () {
    Widget line(FakeUsernameRepository repo, {AppUser user = _asha}) =>
        _host(repo, MyUsernameLine(uid: 'me', displayName: user.name), user: user);

    testWidgets('You shows a "Pick a username" link that opens the picker',
        (tester) async {
      await tester.pumpWidget(line(FakeUsernameRepository()));
      await tester.pumpAndSettle();
      expect(find.text('Pick a username'), findsOneWidget);
      await tester.tap(find.byKey(const Key('you-pick-username')));
      await tester.pumpAndSettle();
      await _settleCheck(tester);
      expect(find.byType(UsernameSheet), findsOneWidget);
      expect(tester.widget<TextField>(_field).controller!.text, 'asha_kaur');
    });

    testWidgets('a sheet closed while it saves: You shows the username (sb44)',
        (tester) async {
      final repo = FakeUsernameRepository();
      await tester.pumpWidget(line(repo));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('you-pick-username')));
      await tester.pumpAndSettle();
      await _settleCheck(tester);
      repo.delay = const Duration(seconds: 2);
      await tester.tap(find.byKey(const Key('username-sheet-save')));
      await tester.pump();
      await tester.tapAt(const Offset(10, 10)); // beside the sheet
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(UsernameSheet), findsNothing);
      repo.delay = Duration.zero;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(repo.claimed, ['asha_kaur']);
      expect(find.text('@asha_kaur'), findsOneWidget);
    });

    testWidgets('You shows @username once picked', (tester) async {
      await tester.pumpWidget(line(FakeUsernameRepository(names: {'me': 'gurpreet'}),
          user: _gurpreet));
      await tester.pumpAndSettle();
      expect(find.text('@gurpreet'), findsOneWidget);
      expect(find.text('Pick a username'), findsNothing);
    });

    testWidgets('nothing at all offline or on Firebase', (tester) async {
      await tester.pumpWidget(line(FakeUsernameRepository()..offline = true));
      await tester.pumpAndSettle();
      expect(find.byType(InkWell), findsNothing);
      await tester.pumpWidget(line(FakeUsernameRepository(supported: false)));
      await tester.pumpAndSettle();
      expect(find.byType(InkWell), findsNothing);
    });
  });

  group('the Username row in Settings', () {
    final row = find.byKey(const Key('settings-username'));

    testWidgets('unread (offline): never "Pick one", a tap reads again (sb49)',
        (tester) async {
      final repo = FakeUsernameRepository(names: {'me': 'asha'})..offline = true;
      await tester.pumpWidget(_host(repo, const SettingsScreen()));
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
      expect(find.text('Pick one'), findsNothing);

      // Picking here would change the one they have, without saying so.
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(UsernameSheet), findsNothing);

      repo.offline = false;
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('@asha'), findsOneWidget);
    });

    testWidgets('none yet: "Pick one" opens the sheet', (tester) async {
      await tester.pumpWidget(
          _host(FakeUsernameRepository(), const SettingsScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Pick one'), findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(UsernameSheet), findsOneWidget);
    });
  });

  // An iPhone SE with the keyboard up and the largest ordinary text size:
  // neither sheet may push Save out of reach (the name sheet can't be closed).
  for (final (name, sheet, save) in [
    ('name', const NameSheet(uid: 'me', askUsername: true, note: kUsernameSheetNote), 'name-sheet-save'),
    ('username', const UsernameSheet(uid: 'me', optional: true), 'username-sheet-save'),
  ]) {
    testWidgets('small phone, large text, keyboard: Save on the $name sheet can be reached (sb43)',
        (tester) async {
      tester.view
        ..physicalSize = const Size(320, 568)
        ..devicePixelRatio = 1
        ..viewInsets = const FakeViewPadding(bottom: 260);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          boardRepositoryProvider.overrideWithValue(FakeBoardRepository()),
          usernameRepositoryProvider.overrideWithValue(FakeUsernameRepository()),
          currentUserProvider.overrideWithValue(_asha),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: Align(alignment: Alignment.bottomCenter, child: sheet),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(Key(save)));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(Key(save))).bottom, lessThanOrEqualTo(568 - 260));
    });
  }
}
