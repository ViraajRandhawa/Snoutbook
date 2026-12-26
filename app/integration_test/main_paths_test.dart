// The main paths of the app, run by a machine on an iPhone simulator
// (.github/workflows/ios-sim.yml): sign up, scan, pick, add a dog, comment,
// archive, delete, no signal, killed halfway, an older version's saved state.
//
// The app is the real one, started by its own main(), against a Supabase and
// an ai-service on the same Mac with this branch's migrations and code. Two
// things are stand-ins: the camera ([SimCamera]) and the models' answers
// (.github/scripts/ios-sim/ai_server.py). People and dogs are made up
// (world.py). Each launch runs one scenario, the one run.py names, with a
// person of its own; a scenario ends by looking in the database, so a screen
// that only says "done" does not pass.
//
// No retries and no fixed sleeps: a test that fails now and then has found
// something.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/common.dart' show Failure;
import 'package:integration_test/integration_test.dart';
import 'package:pawid/core/env/backend.dart';
import 'package:pawid/data/supabase/secure_session_storage.dart';
import 'package:pawid/main.dart' as app;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'sim/phone.dart';

final _scenarios = <String, Future<void> Function(Phone)>{
  'first_run': _firstRun,
  'stays_signed_in': _staysSignedIn,
  'stays_signed_in_after': _staysSignedInAfter,
  'scan_new_dog': _scanNewDog,
  'scan_pick': _scanPick,
  'own_dog': _ownDog,
  'killed_adding': _killedAdding,
  'killed_adding_after': _killedAddingAfter,
  'no_signal': _noSignal,
  'no_signal_after': _noSignalAfter,
  'old_state': _oldState,
  'delete_account': _deleteAccount,
};

void main() {
  // Nothing may wait in here: the binding starts the tests on the next turn of
  // the event loop, and one declared after that is refused, on a white screen.
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Ten frames a second, when the test looks, not all it can draw: that took
  // more than the runner's three cores have, and everything else waited.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  // A simulator turns semantics on at a moment of its own; in the middle of a
  // test that counts as something the test left behind.
  binding.platformDispatcher.semanticsEnabledTestValue = true;
  CameraPlatform.instance = SimCamera();

  testWidgets('the scenario run.py names', (tester) async {
    final world = await askMac('/scenario');
    final phone = Phone(tester, world);
    try {
      await _scenarios[world['name']]!(phone);
    } catch (_) {
      debugPrint('step: failed; the screen says: ${phone.words()}');
      try {
        await phone.shot('failed');
      } on Object catch (e) {
        debugPrint('step: no picture of it: $e'); // what failed matters more
      }
      rethrow;
    }
  }, timeout: Timeout.none);

  tearDownAll(() async {
    // 'success', or what failed: a test's own expectation, or an error the
    // app threw on the way (a layout that overflows, a build that fails).
    final failed = [
      for (final r in binding.results.values)
        if (r != 'success') r is Failure ? '${r.details}' : '$r',
    ];
    await askMac('/done', {
      'ok': failed.isEmpty && binding.results.isNotEmpty,
      'error': failed.isEmpty ? 'the test never ran' : failed.join('\n'),
    });
  });
}

/// The app's own main(), in the test's error zone. main() makes a zone of its
/// own to catch what nobody caught; in the real app every widget runs in it
/// too, here they run in the test's. An error on its way from one to the other
/// is lost to whoever waits for it, so main() gets a zone that doesn't catch,
/// and the test fails with such an error by itself.
void _startApp() {
  var first = true;
  runZoned(app.main, zoneSpecification: ZoneSpecification(
    fork: (self, parent, zone, specification, values) {
      final mains = first;
      first = false;
      return parent.fork(zone, mains ? null : specification, values);
    },
  ));
}

// ---- steps more than one scenario takes

/// Past the intro and in, from a fresh install.
Future<Person> _signIn(Phone p, String who) async {
  final me = p.person(who);
  _startApp();
  await p.tap(key('intro-skip'), seconds: 40);
  await p.tab('My dogs');
  await p.tap(key('my-dogs-sign-up'));
  await p.tap(key('account-sheet-mode'));
  await p.type(field('Email'), me.email);
  await p.type(field('Password'), me.password);
  await p.tap(key('account-sheet-submit'));
  await p.gone(key('account-sheet-title'));
  // Asked once of everyone without a photo.
  await p.tap(key('avatar-prompt-later'));
  await p.gone(key('avatar-prompt'));
  return me;
}

Future<void> _shutter(Phone p) => p.tap(labelled('Take photo'));

/// From Scan to "Which dog?".
Future<void> _scan(Phone p) async {
  await p.tab('Scan');
  await _shutter(p);
  await p.see(find.text('Which dog?'), seconds: 30);
}

/// Name and kind on the Details form, then Add.
Future<void> _fillAndAdd(Phone p, String name) async {
  await p.type(key('register-name'), name);
  await p.putAwayKeyboard();
  await p.tap(key('kind-street'));
  await p.shot('details');
  await p.tap(key('register-add'));
}

Future<void> _added(Phone p, Person me, String name) async {
  await p.see(key('celebration-title'), seconds: 40);
  await p.shot('added');
  expect(await p.count("dogs where registered_by = %s::uuid and name = %s and status = 'active'", [me.id, name]), 1);
  expect(
      await p.count('dog_photos ph join dogs d on d.id = ph.dog_id where d.registered_by = %s::uuid and d.name = %s',
          [me.id, name]),
      2);
}

/// Signing out ends on the sign-in page; from there to My dogs without one.
Future<void> _lookAround(Phone p) async {
  await p.see(find.textContaining('Add community dogs'), seconds: 40);
  await p.down(key('look-around')); // below the edge of an iPad's short window
  await p.tap(key('look-around'));
  await p.tab('My dogs');
}

Finder _menuOf(String dog) => find.byTooltip('Options for $dog');

// ---- the scenarios

Future<void> _firstRun(Phone p) async {
  const email = 'asha@example.test', password = 'a-test-password-1';
  _startApp();
  for (final title in [
    'A notebook for street dogs',
    'Which dog is it?',
    'Look around first',
  ]) {
    await p.see(find.text(title), seconds: 40);
    await p.shot('intro');
    await p.tap(key('intro-next'));
  }
  await p.see(find.text('Want updates near you?'));
  await p.shot('intro');
  await p.tap(key('intro-not-now'));
  await p.tab('Near you');
  await p.shot('map-signed-out');

  await p.tab('My dogs');
  await p.tap(key('my-dogs-sign-up'));
  await p.type(field('Your name'), 'Asha');
  await p.type(field('Email'), email);
  await p.down(field('Password'));
  await p.type(field('Password'), password);
  await p.shot('sign-up');
  await p.down(key('account-sheet-submit'));
  await p.tap(key('account-sheet-submit'));
  // Sent: the sheet says so where it can be read, and turns to signing in.
  await p.see(key('confirm-email-note').hitTestable());
  await p.shot('check-your-mail');
  await p.down(find.text('Sign in'));

  final link = (await askMac('/mail', {'to': email}))['link'] as String;
  // From inside the app: from outside, iOS asks "Open in Snoutbook?" first,
  // which nothing here can answer.
  expect(await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication), isTrue);
  await p.type(key('set-password-field'), password);
  await p.down(key('set-password-again'));
  await p.type(key('set-password-again'), password);
  await p.shot('set-password');
  await p.down(key('set-password-save'));
  await p.tap(key('set-password-save'));

  await p.see(find.text('Confirm your age'));
  await p.down(find.text('I am 18 or older'));
  await p.tap(find.text('I am 18 or older'));
  await p.shot('age');
  await p.down(find.widgetWithText(FilledButton, 'Continue'));
  await p.tap(find.widgetWithText(FilledButton, 'Continue'));
  await p.gone(find.text('Confirm your age'));
  // Two questions, whichever is ready first, but never one over the other.
  final photo = key('avatar-prompt-later'), username = key('username-sheet-later');
  await p.until(() => p.shows(photo) || p.shows(username), 'a first question');
  final (one, other) = p.shows(photo) ? (photo, username) : (username, photo);
  for (final question in [one, other]) {
    await p.see(question);
    if (question == username) await p.aboveKeyboard(key('username-field'));
    await p.shot(question == username ? 'username' : 'profile-photo');
    if (question == one) expect(other, findsNothing, reason: 'one question at a time');
    await p.tap(question);
    await p.gone(question);
  }
  await p.see(find.text('No dogs yet'));
  await p.shot('my-dogs-empty');

  expect(
      await p.count(
          'auth.users u join profiles pr on pr.id = u.id join consents c on c.user_id = u.id '
          "where u.email = %s and u.email_confirmed_at is not null and pr.display_name = 'Asha'",
          [email]),
      1);
}

Future<void> _staysSignedIn(Phone p) async {
  await _signIn(p, 'stays');
  await p.see(find.text('No dogs yet'));
  await p.kill();
}

Future<void> _staysSignedInAfter(Phone p) async {
  _startApp();
  await p.see(labelled('Take photo'), seconds: 40);
  await p.shot('straight-to-scan');
  await p.tab('You');
  await p.tap(key('you-settings'));
  await p.see(key('settings-username'));
  await p.shot('settings');
  await p.down(key('settings-sign-out'));
  await p.shot('settings-end');
  await p.tap(key('settings-sign-out'));
  await p.gone(key('settings-sign-out'));
  await _lookAround(p);
  await p.see(key('my-dogs-sign-up'));
  await p.shot('signed-out');
}

Future<void> _scanNewDog(Phone p) async {
  final me = await _signIn(p, 'scanner');
  await p.tab('Scan');
  await p.see(labelled('Take photo'));
  await p.shot('camera');
  await _scan(p);
  await p.shot('which-dog');
  await p.tap(labelled('New dog'));
  // Back at the camera, with the scan's photo as the first; one more.
  await p.see(labelled('Next, 1 photos'));
  await _shutter(p);
  await p.tap(labelled('Next, 2 photos'));
  await _fillAndAdd(p, 'Pepper');
  await _added(p, me, 'Pepper');
  await p.down(key('celebration-open')); // below an iPad's short window
  await p.tap(key('celebration-open'));
  await p.down(find.text('No comments yet.'));
  await p.shot('dog-page');
}

Future<void> _scanPick(Phone p) async {
  final me = await _signIn(p, 'picker');
  await _scan(p);
  // The closest dogs on the map, whoever added them.
  final dog = p.near.firstWhere((n) => find.text(n).evaluate().isNotEmpty,
      orElse: () => fail('none of ${p.near} offered; the screen says: ${p.words()}'));
  await p.tap(find.text(dog));
  await p.see(key('pick-points'));
  await p.shot('picked');
  await p.until(
      () async => await p.count('meets m join dogs d on d.id = m.dog_id where m.uid = %s::uuid and d.name = %s',
              [me.id, dog]) ==
          1,
      'the meet with $dog in the database');

  await p.tap(find.text('Open page'));
  await p.down(find.widgetWithText(TextField, 'Add a comment'));
  await p.type(find.widgetWithText(TextField, 'Add a comment'), 'Sleeps by the tea stall.');
  await p.tap(key('comment-post'));
  await p.see(find.text('Comment rules'));
  await p.shot('comment-rules');
  await p.tap(find.text('I agree'));
  await p.until(
      () async => await p.count("comments where author_id = %s::uuid and body = 'Sleeps by the tea stall.'", [me.id]) == 1,
      'the comment in the database');
  await p.until(() => find.text('Sleeps by the tea stall.').evaluate().length == 1,
      'the comment once on the page, and the box empty');
  await p.shot('commented');
}

Future<void> _ownDog(Phone p) async {
  final me = await _signIn(p, 'keeper');
  final dog = p.dogOf('keeper');
  Future<String?> status() async =>
      (await p.sql('select status from dogs where registered_by = %s::uuid and name = %s', [me.id, dog]))
          .firstOrNull?['status'] as String?;

  await p.tap(_menuOf(dog));
  await p.tap(find.text('Archive'));
  await p.shot('archive-question');
  await p.tap(find.text('Archive $dog'));
  await p.see(find.text('ARCHIVE'));
  await p.shot('archived');
  expect(await status(), 'archived');

  await p.tap(find.widgetWithText(TextButton, 'Restore'));
  await p.gone(find.text('ARCHIVE'));
  await p.see(_menuOf(dog));
  await p.shot('restored');
  expect(await status(), 'active');

  await p.tap(_menuOf(dog));
  await p.tap(find.text('Delete'));
  await p.type(find.widgetWithText(TextField, 'Type $dog to confirm'), dog);
  await p.shot('delete-question');
  await p.tap(find.text('Delete for good'));
  // The list can be empty before the service has answered.
  await p.see(find.text('$dog was deleted.'), seconds: 30);
  await p.see(find.text('No dogs yet'));
  await p.shot('deleted');
  expect(await status(), isNull);
}

Future<void> _killedAdding(Phone p) async {
  final me = await _signIn(p, 'killed');
  await p.tab('Add dog');
  await p.tap(key('add-dog-take-photo'));
  await _shutter(p);
  await p.see(labelled('Next, 1 photos'));
  await _shutter(p);
  await p.tap(labelled('Next, 2 photos'));
  await p.see(key('register-name'));
  // The photos go up; the dog itself is sent into silence.
  await p.net('silent', ['supabase']);
  await _fillAndAdd(p, 'Bruno');
  await p.until(
      () async => await p.count("storage.objects where bucket_id = 'dog-photos' and owner_id = %s", [me.id]) == 2 ||
          await p.count("storage.objects o where o.bucket_id = 'dog-photos' and not exists "
                  '(select 1 from dog_photos ph where ph.dog_id = split_part(o.name, %s, 1))', ['/']) >=
              2,
      'both photos uploaded');
  await p.shot('adding');
  await p.kill();
}

Future<void> _killedAddingAfter(Phone p) async {
  final me = p.person('killed');
  await p.net('up');
  _startApp();
  await p.see(labelled('Take photo'), seconds: 40);
  await p.tab('My dogs');
  await p.see(find.text('No dogs yet'));
  await p.shot('nothing-half-added');
  expect(await p.count('dogs where registered_by = %s::uuid', [me.id]), 0);

  await p.tab('Add dog');
  await p.tap(key('add-dog-take-photo'));
  await _shutter(p);
  await p.see(labelled('Next, 1 photos'));
  await _shutter(p);
  await p.tap(labelled('Next, 2 photos'));
  await _fillAndAdd(p, 'Bruno');
  await _added(p, me, 'Bruno');
}

Future<void> _noSignal(Phone p) async {
  final me = await _signIn(p, 'offline');
  final dog = p.dogOf('offline');
  // The first is in "Check where they live", which goes nowhere.
  await p.tap(find.text(dog).last);
  await p.down(find.text('No comments yet.'));

  await p.net('off');
  await p.type(find.widgetWithText(TextField, 'Add a comment'), 'Written with no signal.');
  await p.tap(key('comment-post'));
  await p.tap(find.text('I agree'));
  await p.see(find.text('Sorry, your comment didn’t go through. Try again.'), seconds: 40);
  await p.shot('comment-not-sent');
  // What was typed is kept, and in reach once the message over it is gone.
  await p.see(find.text('Written with no signal.').hitTestable());

  await p.net('up');
  await p.tap(key('comment-post'), seconds: 30);
  await p.until(
      () async => await p.count("comments where author_id = %s::uuid and body = 'Written with no signal.'", [me.id]) == 1,
      'the comment, sent once the signal is back', seconds: 30);

  await p.net('off');
  await p.tap(find.byTooltip('Back'));
  await p.tab('Scan');
  await _shutter(p);
  // The answer itself. Not "the ring is gone": right after the shutter it
  // isn't there yet.
  await p.see(find.textContaining('We couldn’t load the dogs around here.'), seconds: 40);
  // It once offered this, with every dog of the street behind the dead line.
  expect(find.text('Register this dog'), findsNothing);
  await p.tester.pump(const Duration(seconds: 2)); // the stamp has come down
  await p.shot('scan-with-no-signal');
  await p.net('up');
  await p.tap(find.text('Try again')); // the same photo, in the same place
  await p.see(find.text('Which dog?'), seconds: 40);

  await p.net('off');
  await p.kill();
}

Future<void> _noSignalAfter(Phone p) async {
  // Started with no signal: still signed in, and it says what is wrong.
  _startApp();
  await p.see(labelled('Take photo'), seconds: 40);
  await p.shot('started-with-no-signal');
  await p.tab('My dogs');
  await p.see(key('my-dogs-retry'), seconds: 40);
  await p.shot('my-dogs-no-signal');
  await p.net('up');
  await p.tap(key('my-dogs-retry'));
  await p.see(find.text(p.dogOf('offline')), seconds: 40);
  await p.shot('signal-back');
}

Future<void> _oldState(Phone p) async {
  // Builds before the Keychain (security L2) kept the session in the
  // preferences, and knew nothing of the intro. The same phone, updated.
  final me = p.person('updated');
  final client = HttpClient();
  final request = await client.postUrl(Uri.parse('$kSupabaseUrl/auth/v1/token?grant_type=password'));
  request.headers
    ..set('apikey', kSupabaseAnonKey)
    ..contentType = ContentType.json;
  request.write(jsonEncode({'email': me.email, 'password': me.password}));
  final session = await utf8.decodeStream(await request.close());
  client.close();
  final prefs = await SharedPreferences.getInstance();
  final where = sessionKeyFor(kSupabaseUrl);
  await prefs.setString(where, session);

  _startApp();
  await p.see(labelled('Take photo'), seconds: 40);
  await p.tap(key('avatar-prompt-later'));
  await p.tab('My dogs');
  await p.see(find.text(p.dogOf('updated')));
  await p.shot('still-signed-in');
  await prefs.reload();
  expect(prefs.getString(where), isNull, reason: 'the session moved to the Keychain');
}

Future<void> _deleteAccount(Phone p) async {
  final me = await _signIn(p, 'leaver');
  final dog = p.dogOf('leaver');
  await p.see(find.text(dog));
  await p.tab('You');
  await p.tap(key('you-settings'));
  await p.down(key('settings-delete'));
  await p.tap(key('settings-delete'));
  await p.see(find.text('You can’t undo this.'));
  await p.down(find.byType(TextField));
  await p.type(find.byType(TextField), 'DELETE');
  await p.putAwayKeyboard();
  await p.down(find.text('Delete my account'));
  await p.shot('delete-account');
  await p.tap(find.text('Delete my account'));
  await p.gone(find.text('Delete my account'), seconds: 40);
  await p.see(find.textContaining('Add community dogs'), seconds: 40);
  await p.shot('account-deleted');
  await _lookAround(p);
  await p.see(key('my-dogs-sign-up'));

  expect(await p.count('auth.users where id = %s::uuid', [me.id]), 0);
  expect(await p.count('profiles where id = %s::uuid', [me.id]), 0);
  // Said on the page: the dog stays, with no one's name on it.
  expect(await p.count("dogs where name = %s and status = 'active' and registered_by is null", [dog]), 1);
}
