// The hands and eyes of main_paths_test.dart: it asks .github/scripts/ios-sim/
// run.py, on the Mac beside the simulator, for what a test inside the app
// can't do itself (a picture of the whole screen, no signal, the link in a
// mail, killing the app, a look at the local database), and it waits for the
// screen instead of guessing how long something takes.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

// The camera is the one part replaced here, at its plugin's own seam.
// ignore: depend_on_referenced_packages
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../site_dogs.dart';

typedef Person = ({String id, String name, String email, String password});

/// What run.py answers.
Future<Map<String, dynamic>> askMac(String path, [Map<String, Object?> body = const {}]) async {
  // run.py reads the phone's log up to here, for errors nobody caught.
  if (path == '/done' || path == '/kill') debugPrint('the end: $path');
  final client = HttpClient();
  try {
    final request = await client.post('127.0.0.1', 8702, path);
    final bytes = utf8.encode(jsonEncode(body));
    request.contentLength = bytes.length; // or it goes in chunks, which run.py can't read
    request.add(bytes);
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    if (response.statusCode != 200) throw StateError('$path: $text');
    return (jsonDecode(text) as Map<String, dynamic>?) ?? const {};
  } finally {
    client.close(force: true);
  }
}

class Phone {
  Phone(this.tester, this._world);

  final WidgetTester tester;
  final Map<String, dynamic> _world;

  Person person(String key) {
    final p = (_world['people'] as Map)[key] as Map;
    return (
      id: p['id'] as String,
      name: p['name'] as String,
      email: p['email'] as String,
      password: p['password'] as String,
    );
  }

  /// The dog [key] had before the test.
  String dogOf(String key) => (_world['own'] as Map)[key] as String;

  /// The dogs near where the phone is.
  List<String> get near => (_world['near'] as List).cast();

  Future<void> shot(String name) async {
    _say('picture $name');
    await tester.pump(); // what is true now, not at the last look
    await askMac('/shot', {'name': name});
  }

  /// What [f] looks for. Not '$f': that lists what it found last, and fails on
  /// one that has left the screen since.
  String _name(Finder f) => f.describeMatch(Plurality.many);

  /// In the phone's log, with the time: where a slow or stuck one was.
  void _say(String step) => debugPrint('step: $step');

  /// 'up', 'off' (refused at once, like no signal) or 'silent' (taken and
  /// never answered, like a dead one). [which]: 'supabase', 'ai' or both.
  Future<void> net(String mode, [List<String>? which]) {
    _say('net $mode');
    return askMac('/net', {'mode': mode, 'which': ?which});
  }

  Future<List<Map<String, dynamic>>> sql(String q, [List<Object> args = const []]) async =>
      ((await askMac('/sql', {'q': q, 'args': args}))['rows'] as List).cast();

  Future<int> count(String q, [List<Object> args = const []]) async =>
      (await sql('select count(*)::int as n from $q', args)).single['n'] as int;

  /// Kills the app where it stands. Never returns: the runner starts the next
  /// scenario in a new launch.
  Future<Never> kill() async {
    await askMac('/kill');
    await Completer<void>().future;
    throw StateError('still alive');
  }

  // ---- looking

  /// Pumps until [ok], or fails saying what the screen showed instead, and
  /// what the app said meanwhile: its messages are gone after 4 s.
  Future<void> until(FutureOr<bool> Function() ok, String what, {int seconds = 20}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    final said = <String>{};
    while (!await ok()) {
      for (final e in find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)).evaluate()) {
        if (said.add(_text(e))) _say('the app says: ${_text(e)}');
      }
      if (DateTime.now().isAfter(end)) {
        final messages = said.isEmpty ? '' : 'the app said: ${said.join(' | ')}; ';
        fail('waited $seconds s for $what; ${messages}the screen says: ${words()}');
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  bool shows(Finder f) => f.evaluate().isNotEmpty;

  Future<void> see(Finder f, {int seconds = 20}) =>
      until(() => f.evaluate().isNotEmpty, _name(f), seconds: seconds);

  Future<void> gone(Finder f, {int seconds = 20}) =>
      until(() => f.evaluate().isEmpty, '${_name(f)} to go', seconds: seconds);

  String _text(Element e) => (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText() ?? '';

  /// Every text a person could read now.
  String words() => find
      .byType(Text)
      .hitTestable()
      .evaluate()
      .map(_text)
      .where((s) => s.trim().isNotEmpty)
      .join(' | ');

  // ---- touching

  /// Taps [f] once a finger could: it is there, scrolled to, and nothing
  /// covers it.
  Future<void> tap(Finder f, {int seconds = 20}) async {
    await see(f, seconds: seconds);
    if (f.hitTestable().evaluate().isEmpty) {
      await tester.ensureVisible(f.first);
      await tester.pump(const Duration(milliseconds: 400));
    }
    await until(() => f.hitTestable().evaluate().isNotEmpty, '${_name(f)} to be reachable', seconds: seconds);
    await _still(f.hitTestable().first);
    _say('tap ${_name(f)}');
    await tester.tap(f.hitTestable().first);
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Scrolls the page to [f]: a list builds only the rows near the screen.
  Future<void> down(Finder f) async {
    // Not a text field's own, which goes sideways.
    final pages = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).hitTestable();
    await see(pages);
    await tester.scrollUntilVisible(f, 300, scrollable: pages.last);
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Waits out a slide or a rise: a tap lands where the thing is, not where
  /// it was.
  Future<void> _still(Finder f) async {
    var last = tester.getRect(f);
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 80));
      if (f.evaluate().isEmpty) return;
      final now = tester.getRect(f);
      if (now == last) return;
      last = now;
    }
  }

  /// The keyboard is up and [field] sits above it. A page scrolls to its field
  /// only in the frame after the keyboard's height came in; until then the
  /// field is under the keyboard, or not in a long list at all.
  Future<void> aboveKeyboard(Finder field) async {
    final view = tester.view;
    var last = 0.0;
    await until(() {
      final now = view.viewInsets.bottom, risen = now > 0 && now == last;
      last = now;
      return risen;
    }, 'the keyboard to come up');
    await until(() {
      final seen = field.hitTestable();
      if (seen.evaluate().isEmpty) return false;
      final keyboard = (view.physicalSize.height - view.viewInsets.bottom) / view.devicePixelRatio;
      return tester.getRect(seen.first).bottom <= keyboard;
    }, '${_name(field)} to be above the keyboard', seconds: 5);
  }

  Future<void> type(Finder field, String text) async {
    await tap(field);
    await aboveKeyboard(field);
    await tester.enterText(field, text);
    await tester.pump(const Duration(milliseconds: 200));
  }

  Future<void> putAwayKeyboard() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// A tab of the menu.
  Future<void> tab(String label) => tap(find.byWidgetPredicate((w) =>
      w is Semantics &&
      (w.properties.label == label || w.properties.label == '$label, new') &&
      (w.properties.button ?? false)));
}

Finder key(String k) => find.byKey(Key(k));

/// A field by its label.
Finder field(String label) => find.widgetWithText(TextFormField, label);

/// What a screen reader calls it: buttons with a picture and no words.
Finder labelled(Pattern label) => find.byWidgetPredicate(
    (w) => w is Semantics && label.allMatches(w.properties.label ?? '').isNotEmpty,
    description: 'something labelled $label');

/// A camera that sees one of the site's dogs. Each dog gives two photos, the
/// second mirrored: another angle of the same dog.
class SimCamera extends CameraPlatform {
  SimCamera({int dog = 0}) : _photos = _anglesOf(base64Decode(siteDogs[dog].jpeg));

  final List<Uint8List> _photos;
  final _started = StreamController<CameraInitializedEvent>.broadcast();
  int _taken = 0;
  int _cameras = 0;

  static List<Uint8List> _anglesOf(Uint8List jpeg) =>
      [jpeg, img.encodeJpg(img.flipHorizontal(img.decodeJpg(jpeg)!), quality: 88)];

  Uint8List get _sees => _photos[_taken % _photos.length];

  @override
  Future<List<CameraDescription>> availableCameras() async => const [
        CameraDescription(
            name: 'sim', lensDirection: CameraLensDirection.back, sensorOrientation: 90),
      ];
  @override
  Future<int> createCamera(CameraDescription d, ResolutionPreset? p,
          {bool enableAudio = false}) async =>
      ++_cameras;
  @override
  Future<void> initializeCamera(int id,
          {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async =>
      _started.add(CameraInitializedEvent(
          id, 1280, 960, ExposureMode.auto, true, FocusMode.auto, true));
  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int id) =>
      _started.stream.where((e) => e.cameraId == id);
  @override
  Stream<CameraErrorEvent> onCameraError(int id) => StreamController<CameraErrorEvent>().stream;
  @override
  Stream<CameraClosingEvent> onCameraClosing(int id) =>
      StreamController<CameraClosingEvent>().stream;
  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      StreamController<DeviceOrientationChangedEvent>().stream;
  @override
  Future<XFile> takePicture(int id) async {
    final file = File('${Directory.systemTemp.path}/sim-$_taken.jpg');
    await file.writeAsBytes(_sees, flush: true);
    _taken++;
    return XFile(file.path);
  }

  @override
  Widget buildPreview(int id) => Image.memory(_sees, fit: BoxFit.cover, gaplessPlayback: true);
  @override
  Future<double> getMinZoomLevel(int id) async => 1;
  @override
  Future<double> getMaxZoomLevel(int id) async => 4;
  @override
  Future<void> setZoomLevel(int id, double zoom) async {}
  @override
  Future<void> setFlashMode(int id, FlashMode mode) async {}
  @override
  Future<void> setFocusMode(int id, FocusMode mode) async {}
  @override
  Future<void> setExposureMode(int id, ExposureMode mode) async {}
  @override
  Future<void> setFocusPoint(int id, Point<double>? point) async {}
  @override
  Future<void> setExposurePoint(int id, Point<double>? point) async {}
  @override
  Future<void> lockCaptureOrientation(int id, DeviceOrientation o) async {}
  @override
  Future<void> unlockCaptureOrientation(int id) async {}
  @override
  Future<void> pausePreview(int id) async {}
  @override
  Future<void> resumePreview(int id) async {}
  @override
  Future<void> dispose(int id) async {}
}
