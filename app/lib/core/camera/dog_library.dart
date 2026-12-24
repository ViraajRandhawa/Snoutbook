import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../images/dog_vision.dart' show kVisionMinDogConfidence;
import '../images/image_pipeline.dart' show kPickEdge, normalizeImage;
import '../images/lost_photo.dart' show addDogPick;
import '../location/photo_location.dart';
import '../location/scan_place.dart';
import 'camera_shot.dart';

/// Photos access, as iOS reports it. [unsupported]: no PhotoKit here (Android,
/// tests); the album page then offers the system picker only.
enum LibraryAccess { notDetermined, restricted, denied, authorized, limited, unsupported }

extension LibraryAccessX on LibraryAccess {
  bool get canRead =>
      this == LibraryAccess.authorized || this == LibraryAccess.limited;
}

/// One recent library photo for the album grid: a small upright thumbnail only.
@immutable
class LibraryPhoto {
  const LibraryPhoto({required this.id, required this.thumb, this.dog});

  /// PhotoKit's local identifier.
  final String id;
  final Uint8List thumb;

  /// Vision saw a dog in it; null while not checked yet.
  final bool? dog;

  LibraryPhoto withDog(bool? dog) => LibraryPhoto(id: id, thumb: thumb, dog: dog);
}

/// The phone's photo library for the album page and the camera's gallery
/// button (spec 3.3). The real one is PhotoKit over `snoutbook/dog_library`
/// (`ios/Runner/DogVision.swift`).
abstract interface class DogLibrary {
  Future<LibraryAccess> status();

  /// Asks for access (once; after that iOS answers from memory).
  Future<LibraryAccess> request();

  /// The newest photos, newest first, at once: thumbnails only, with a dog
  /// flag where it is already known (see [dogFlags]).
  Future<List<LibraryPhoto>> recent();

  /// Whether each of [ids] has a dog in it (Vision, slow the first time,
  /// remembered after). A photo that can't be checked is left out.
  Future<Map<String, bool>> dogFlags(List<String> ids);

  /// One photo full size, as a ready [CameraShot] (normalized, no EXIF), with
  /// PhotoKit's date and place. Null if it can't be had (deleted, offline).
  Future<CameraShot?> load(String id);

  /// The newest photo's thumbnail for the gallery button, or null. Never asks.
  Future<Uint8List?> latestThumb();

  /// iOS's "Select More Photos" sheet (limited access). True when shown.
  Future<bool> manage();

  /// The system picker: up to [limit] photos, each ready as it is prepared.
  Stream<CameraShot> pick(int limit);
}

class ChannelDogLibrary implements DogLibrary {
  const ChannelDogLibrary();

  static const MethodChannel channel = MethodChannel('snoutbook/dog_library');

  static bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Future<LibraryAccess> status() => _access('status');

  @override
  Future<LibraryAccess> request() => _access('request');

  Future<LibraryAccess> _access(String method) async {
    if (!_ios) return LibraryAccess.unsupported;
    try {
      final name = await channel.invokeMethod<String>(method);
      return LibraryAccess.values.asNameMap()[name] ?? LibraryAccess.denied;
    } on MissingPluginException {
      return LibraryAccess.unsupported;
    } on PlatformException {
      return LibraryAccess.unsupported;
    }
  }

  @override
  Future<List<LibraryPhoto>> recent() async {
    if (!_ios) return const [];
    try {
      final raw = await channel.invokeListMethod<Object?>('recent', {
        'scan': 60,
        'edge': 400,
      });
      return [
        for (final e in raw ?? const <Object?>[])
          if (e is Map<Object?, Object?> &&
              e['id'] is String &&
              e['thumb'] is Uint8List)
            LibraryPhoto(
              id: e['id']! as String,
              thumb: e['thumb']! as Uint8List,
              dog: e['dog'] is bool ? e['dog']! as bool : null,
            ),
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  @override
  Future<Map<String, bool>> dogFlags(List<String> ids) async {
    if (!_ios || ids.isEmpty) return const {};
    try {
      final raw = await channel.invokeMapMethod<String, Object?>('dogs', {
        'ids': ids,
        'minConfidence': kVisionMinDogConfidence,
      });
      return {
        for (final e in (raw ?? const <String, Object?>{}).entries)
          if (e.value is bool) e.key: e.value! as bool,
      };
    } on MissingPluginException {
      return const {};
    } on PlatformException {
      return const {};
    }
  }

  @override
  Future<CameraShot?> load(String id) async {
    if (!_ios) return null;
    try {
      final raw = await channel
          .invokeMapMethod<String, Object?>(
              'load', {'id': id, 'edge': kPickEdge});
      final jpeg = raw?['jpeg'];
      if (raw == null || jpeg is! Uint8List) return null;
      final bytes = await compute(normalizeImage, jpeg);
      return CameraShot(
        bytes: bytes,
        source: ShotSource.library,
        takenAt: _date(raw['taken']),
        photoPlace: libraryPlace(raw),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<Uint8List?> latestThumb() async {
    if (!_ios) return null;
    try {
      return await channel.invokeMethod<Uint8List>('latest', {'edge': 132});
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<bool> manage() async {
    if (!_ios) return false;
    try {
      return await channel.invokeMethod<bool>('manage') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Stream<CameraShot> pick(int limit) => pickLibraryShots(limit);
}

/// PhotoKit's place for a loaded photo, or null when it has none. An accuracy
/// that is missing or invalid is unknown (infinite), never "exact": the place
/// still names the cell but is not ranked as precise.
@visibleForTesting
ScanPlace? libraryPlace(Map<String, Object?> raw) {
  final lat = raw['lat'], lng = raw['lng'];
  if (lat is! num || lng is! num) return null;
  if (!lat.isFinite || !lng.isFinite || lat.abs() > 90 || lng.abs() > 180) {
    return null;
  }
  if (lat == 0 && lng == 0) return null;
  final accuracy = raw['accuracy'];
  return ScanPlace(
    lat: lat.toDouble(),
    lon: lng.toDouble(),
    accuracyMetres: accuracy is num && accuracy.isFinite && accuracy >= 0
        ? accuracy.toDouble()
        : double.infinity,
  );
}

DateTime? _date(Object? ms) =>
    ms is num && ms.isFinite ? DateTime.fromMillisecondsSinceEpoch(ms.round()) : null;

/// The system picker (Android, "All photos", denied access on iOS): up to
/// [limit] photos, yielded one by one as each is prepared off the UI isolate,
/// the place read from EXIF before it is stripped (ADR-0029).
Stream<CameraShot> pickLibraryShots(int limit) async* {
  if (limit <= 0) return;
  final picker = ImagePicker();
  // pickMultiImage refuses a limit below 2.
  final files = await addDogPick(() async => limit == 1
      ? [
          ?await picker.pickImage(
              source: ImageSource.gallery,
              maxWidth: kPickEdge,
              maxHeight: kPickEdge),
        ]
      : await picker.pickMultiImage(
          limit: limit, maxWidth: kPickEdge, maxHeight: kPickEdge));
  for (final file in files.take(limit)) {
    try {
      final prepared = await compute(_prepare, await file.readAsBytes());
      yield CameraShot(
        bytes: prepared.bytes,
        source: ShotSource.library,
        photoPlace: prepared.place,
      );
    } on FormatException {
      // Not an image we can read (a RAW, a broken file): skip just that one.
    }
  }
}

({Uint8List bytes, ScanPlace? place}) _prepare(Uint8List raw) =>
    (bytes: normalizeImage(raw), place: photoPlace(raw));

/// For widget tests: a library with [photos], [access] and loadable [shots].
class FakeDogLibrary implements DogLibrary {
  FakeDogLibrary({
    this.access = LibraryAccess.authorized,
    this.afterRequest,
    this.photos = const [],
    Map<String, CameraShot>? shots,
    this.picked = const [],
  }) : shots = shots ?? {};

  LibraryAccess access;
  LibraryAccess? afterRequest;
  List<LibraryPhoto> photos;
  final Map<String, CameraShot> shots;
  List<CameraShot> picked;
  int requests = 0;
  int manages = 0;

  @override
  Future<LibraryAccess> status() async => access;

  @override
  Future<LibraryAccess> request() async {
    requests++;
    if (afterRequest != null) access = afterRequest!;
    return access;
  }

  /// [recent] hands out [photos] with no dog flags when true, as a first
  /// open does; [dogFlags] then answers from [photos]' own flags.
  bool unchecked = false;

  @override
  Future<List<LibraryPhoto>> recent() async {
    if (!access.canRead) return const [];
    return unchecked ? [for (final p in photos) p.withDog(null)] : photos;
  }

  /// Held open by a test to see the page before the flags arrive.
  Completer<void>? flagsGate;
  int flagCalls = 0;

  @override
  Future<Map<String, bool>> dogFlags(List<String> ids) async {
    flagCalls++;
    await flagsGate?.future;
    return {
      for (final p in photos)
        if (ids.contains(p.id) && p.dog != null) p.id: p.dog!,
    };
  }

  @override
  Future<CameraShot?> load(String id) async => shots[id];

  @override
  Future<Uint8List?> latestThumb() async =>
      access.canRead && photos.isNotEmpty ? photos.first.thumb : null;

  @override
  Future<bool> manage() async {
    manages++;
    return access == LibraryAccess.limited;
  }

  @override
  Stream<CameraShot> pick(int limit) => Stream.fromIterable(picked.take(limit));
}

final dogLibraryProvider = Provider<DogLibrary>((ref) => const ChannelDogLibrary());
