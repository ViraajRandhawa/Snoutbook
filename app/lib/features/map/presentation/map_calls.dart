import 'package:flutter/services.dart';

/// Runs [calls] to a MapLibre map. A map can be closed while a call is on its
/// way to the phone's side, which then fails: with a [PlatformException] if
/// that side is still closing, with a [MissingPluginException] once it is gone.
/// Only then, when [isOpen] says the map is no longer shown, is the failure
/// dropped. On an open map it is a real error and goes through.
Future<void> runMapCalls(
  bool Function() isOpen,
  Future<void> Function() calls,
) async {
  try {
    await calls();
  } on PlatformException {
    if (isOpen()) rethrow;
  } on MissingPluginException {
    if (isOpen()) rethrow;
  }
}
