import 'package:flutter/material.dart';

/// For `SnackBar.persist` on a message with a button. Left alone, Flutter
/// keeps such a message up until it is dismissed, and every later message
/// waits behind it. Here it goes after a few seconds like the others, except
/// with a screen reader on: finding the button takes longer then.
bool messageStays(ScaffoldMessengerState messenger) =>
    MediaQuery.maybeAccessibleNavigationOf(messenger.context) ?? false;
