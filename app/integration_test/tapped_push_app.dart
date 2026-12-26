// The app that .github/scripts/ios-tap.sh taps notifications for: our own
// notification code and nothing else. It writes down each start and each tap
// it is told about. Not a test by itself: a real tap on a real notification
// needs the phone's own screen (.github/ios-tap/TapTests.swift).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pawid/data/supabase/supabase_push_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final file =
      File('${(await getApplicationDocumentsDirectory()).path}/taps.txt');
  void note(String what) =>
      file.writeAsStringSync('$what\n', mode: FileMode.append, flush: true);
  note('started');
  SupabasePushRepository(SupabaseClient('http://127.0.0.1', 'none'))
      .taps()
      .listen((data) => note('tap ${jsonEncode(data)}'));
  runApp(const MaterialApp(home: Text('Waiting for a tap')));
  // Asks on the first start; TapTests taps Allow.
  await const MethodChannel(SupabasePushRepository.channelName)
      .invokeMethod<bool>('request');
}
