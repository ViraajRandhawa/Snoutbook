import 'package:flutter/services.dart' show PlatformException;

/// Why the camera or the photo library gave no photo, in words for the
/// person. Every place that opens either one says this rather than nothing.
String pickFailedText(Object error) => switch (error) {
      PlatformException(code: 'camera_access_denied') =>
        'Snoutbook can’t use the camera. Allow it in Settings › Snoutbook, '
            'or choose from your library.',
      PlatformException(code: 'photo_access_denied') =>
        'Snoutbook can’t see your photos. Allow it in Settings › Snoutbook, '
            'or take a photo.',
      _ => 'Couldn’t open that. Try again.',
    };
