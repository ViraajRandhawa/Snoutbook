import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import '../../../core/camera/camera_shot.dart' show kMaxDogPhotos, kMinDogPhotos;
import '../../../core/env/backend.dart';
import '../../../core/icons/phosphor_icons.dart';
import '../../../core/images/dog_vision.dart';
import '../../../core/images/image_pipeline.dart';
import '../../../core/images/key_frame.dart';
import '../../../core/images/pick_failed.dart';
import '../../../core/images/same_photo.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/busy.dart';
import '../../../core/widgets/decode_width.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/key_photo_framer.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../data/ai_client/ai_client.dart'
    show PhotoKeptException, PhotoKeptReason, PhotoNotAllowedException;
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/supabase/refusal.dart';
import '../../auth/application/auth_controller.dart';
import '../../map/data/pin_cache.dart';
import 'dog_profile_screen.dart' show dogByIdProvider, watchDogForPage;

/// A photo's bytes, for framing it or making it the key photo: inline, or
/// fetched from the public bucket. Null when it can't be had.
final photoBytesProvider =
    Provider<Future<Uint8List?> Function(DogPhotoDoc)>((ref) => (doc) async {
          final inline = doc.inlineData;
          if (inline != null) return base64Decode(inline);
          final path = doc.storagePath;
          final url = path == null || !kSupabase ? null : dogPhotoUrl(path);
          if (url == null) return null;
          final res = await http
              .get(Uri.parse(url))
              .timeout(const Duration(seconds: 20));
          return res.statusCode == 200 ? res.bodyBytes : null;
        });

/// The short tag the wizard puts on a photo Apple Vision flags
/// (register_screen.dart `verdictTag`), or null when it looks fine or the
/// phone can't tell.
String? photoCheckTag(DogVerdict verdict) => switch (verdict) {
      DogVerdict.noDog => 'NO DOG?',
      DogVerdict.tooSmall => 'TOO SMALL',
      DogVerdict.tooBlurry => 'BLURRY',
      _ => null,
    };

enum _PhotoAction { makeKey, frame, remove }

/// Where a photo being added is (sb31): it shows as its own tile from the
/// moment it is picked, so a tap is never followed by a silent gap.
enum _UploadState { checking, waiting, sending, failed, done }

class _Upload {
  _Upload(this.bytes, this.n);

  final Uint8List bytes;

  /// Its number in this sheet, for its key.
  final int n;
  _UploadState state = _UploadState.checking;

  /// False when trying again can't help (too large, refused by the filter).
  bool canRetry = true;

  /// The id it is saved under, kept for a retry: a photo the last try did
  /// save is not added a second time (L9).
  String? photoId;

  /// Still takes one of the dog's photo places: not refused for good.
  bool get counts => !(state == _UploadState.failed && !canRetry);

  /// The photo list it was saved against: the tile gives way to the real one
  /// when the next list comes.
  Object? doneWith;

  bool get busy =>
      state != _UploadState.failed && state != _UploadState.done;
}

/// The photos part of the owner's Edit sheet: add, remove, frame and choose
/// the key photo. Each change saves at once, apart from the sheet's Save.
/// Messages show here, because a snack bar would sit behind the sheet.
class DogPhotoEditor extends ConsumerStatefulWidget {
  const DogPhotoEditor({super.key, required this.dog});

  final Dog dog;

  @override
  ConsumerState<DogPhotoEditor> createState() => _DogPhotoEditorState();
}

class _DogPhotoEditorState extends ConsumerState<DogPhotoEditor> {
  /// The dog's photos as last built, key first.
  List<DogPhotoDoc> _shown = const [];

  /// The dog as stored now, so a new key photo shows without reopening.
  late Dog _dog = widget.dog;

  /// For [_reload], which may run after the sheet has closed.
  late final ProviderContainer _container;

  @override
  void initState() {
    super.initState();
    _container = ProviderScope.containerOf(context, listen: false);
  }

  String? _notice;

  /// Photos being added, in the order picked (sb31).
  final _uploads = <_Upload>[];
  var _uploadCount = 0;
  bool _sending = false;

  /// Photos being removed (dimmed, with a spinner), and removed ones the
  /// photo list hasn't caught up with yet.
  final _removing = <String>{};
  final _gone = <String>{};

  /// The key photo just chosen, until the dog's own record says so.
  String? _keyId;

  /// The photo list as last built.
  Object? _listSeen;

  /// setState, or just the change once the sheet has closed (an upload
  /// carries on without it).
  void _set(VoidCallback change) {
    if (mounted) {
      setState(change);
    } else {
      change();
    }
  }

  /// The page's messenger, kept so a word that comes after the Edit sheet
  /// closed (a photo held for review, one that failed) is still said (L12).
  ScaffoldMessengerState? _messenger;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  void _say(String? text) {
    if (mounted) {
      setState(() => _notice = text);
    } else if (text != null) {
      _messenger?.showSnackBar(SnackBar(content: Text(text)));
    }
  }

  void _warn(String text) {
    Haptics.warning();
    _say(text);
  }

  /// Through the container, not [ref]: an upload carries on after the sheet
  /// closes, and the dog's page must still hear of it.
  void _reload() {
    _container.invalidate(dogByIdProvider(_dog.id));
    _container.invalidate(dogPhotosProvider(_dog.id));
  }

  /// Camera or library, up to [kMaxDogPhotos] in all, with the wizard's check
  /// (Apple Vision: a dog, big and sharp enough). A photo it flags is asked
  /// about, not refused, as in the wizard; the AI service's own gate decides
  /// whether scans can use it. Each photo shows as a tile at once, with its
  /// own progress, and one that fails stays with Retry (sb31).
  Future<void> _add() async {
    final me = ref.read(currentUserProvider);
    if (me == null) return;
    _say(null);
    // A refused tile waiting to be removed takes no place (M9).
    final room =
        kMaxDogPhotos - _shown.length - _uploads.where((u) => u.counts).length;
    if (room <= 0) {
      _warn('A dog has at most $kMaxDogPhotos photos. Remove one first.');
      return;
    }
    final source = await showSpringSheet<ImageSource>(
      context: context,
      builder: (context, scroll) => _PhotoSourceSheet(scroll: scroll),
    );
    if (source == null || !mounted) return;
    final picked = <Uint8List>[];
    try {
      if (source == ImageSource.camera) {
        final bytes = await ref.read(imageCaptureProvider)(ImageSource.camera);
        if (bytes != null) picked.add(bytes);
      } else {
        await for (final bytes in ref.read(galleryPickProvider)(room)) {
          picked.add(bytes);
        }
      }
    } catch (e) {
      // Camera or photos turned off for Snoutbook: say so, not nothing (M7).
      _warn(pickFailedText(e));
      return;
    }
    if (picked.isEmpty || !mounted) return;

    // The same photo picked twice, or already on its way, goes once (M9).
    final fresh = <Uint8List>[];
    for (final bytes in picked) {
      final seen = [...fresh, for (final u in _uploads) if (u.counts) u.bytes];
      if (!seen.any((b) => samePhoto(b, bytes))) fresh.add(bytes);
    }
    if (fresh.length < picked.length) {
      _say(picked.length - fresh.length == 1
          ? 'That photo is already here, so it was left out.'
          : 'Some photos were already here, so they were left out.');
    }
    if (fresh.isEmpty) return;

    final batch = [
      for (final bytes in fresh.take(room)) _Upload(bytes, _uploadCount++),
    ];
    setState(() => _uploads.addAll(batch));

    final vision = ref.read(dogVisionProvider);
    final tags = [
      for (final u in batch) ?photoCheckTag((await vision.check(u.bytes)).verdict),
    ];
    if (!mounted) return;
    if (tags.isNotEmpty) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) =>
            AddFlaggedPhotoDialog(tags: tags, count: batch.length),
      );
      if (!mounted) return;
      if (go != true) {
        setState(() => _uploads.removeWhere(batch.contains));
        return;
      }
    }
    setState(() {
      for (final u in batch) {
        u.state = _UploadState.waiting;
      }
    });
    await _send(me.uid);
  }

  /// Sends the waiting photos one at a time. Keeps going if the sheet is
  /// closed: the photos still save.
  Future<void> _send(String uid) async {
    if (_sending) return;
    _sending = true;
    final repo = ref.read(dogRepositoryProvider);
    final dogId = _dog.id;
    var held = 0;
    try {
      while (true) {
        final next =
            _uploads.where((u) => u.state == _UploadState.waiting).firstOrNull;
        if (next == null) break;
        _set(() => next.state = _UploadState.sending);
        next.photoId ??= newPhotoId();
        try {
          held += await repo.addBodyPhotos(dogId, [next.bytes],
              uploadedBy: uid, photoIds: [next.photoId!]);
          _set(() {
            next.state = _UploadState.done;
            next.doneWith = _listSeen;
          });
          if (mounted) _reload();
        } on PhotoTooLargeException {
          _failed(next, 'That photo is too large. Try another one.',
              retry: false);
        } on PhotoNotAllowedException catch (e) {
          _failed(next, e.message, retry: false);
        } catch (e) {
          // A refusal (the photo cap, a limit) says so and is not offered
          // again (H14); anything else is the connection.
          final why = refusalOf(e);
          if (why != null) {
            _failed(next, why.message, retry: why.retry);
          } else {
            _failed(next, "That photo didn't upload. Tap it to try again.");
          }
        }
      }
    } finally {
      _sending = false;
    }
    if (held > 0) {
      _say(held == 1
          ? 'One photo is waiting for a quick review before it shows.'
          : '$held photos are waiting for a quick review before they show.');
    }
  }

  void _failed(_Upload u, String why, {bool retry = true}) {
    if (mounted) Haptics.warning();
    _set(() {
      u.state = _UploadState.failed;
      u.canRetry = retry;
    });
    // With the sheet closed there is no photo to tap: say what to do.
    _say(mounted ? why : 'A photo for ${_dog.name} didn’t upload. Add it again.');
  }

  void _retry(_Upload u) {
    final me = ref.read(currentUserProvider);
    if (me == null) return;
    _say(null);
    setState(() => u.state = _UploadState.waiting);
    _send(me.uid);
  }

  void _discard(_Upload u) {
    _say(null);
    setState(() => _uploads.remove(u));
  }

  /// Asks first, then the AI service deletes the photo, its Storage object and
  /// its vector. A dog keeps [kMinDogPhotos]. Removing the key photo makes
  /// the next photo the key first (its hero and map thumbnail are cut here,
  /// on the phone), then removes it.
  Future<void> _remove(DogPhotoDoc doc, {required bool isKey}) async {
    final tooFew = '${_dog.name} needs at least $kMinDogPhotos photos. '
        'Add one before you remove one.';
    const keyFirst = 'Make another photo the key photo first.';
    if (_shown.length - _removing.length <= kMinDogPhotos) {
      _warn(tooFew);
      return;
    }
    DogPhotoDoc? nextKey;
    if (isKey) {
      for (final other in _shown) {
        if (other.id != doc.id && !_removing.contains(other.id)) {
          nextKey = other;
          break;
        }
      }
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => RemovePhotoDialog(dogName: _dog.name, isKey: isKey),
    );
    if (ok != true || !mounted) return;

    // The tile dims with a spinner until the server answers (sb31); a
    // failure puts it back as it was, with why.
    final repo = ref.read(dogRepositoryProvider);
    final dogId = _dog.id;
    final next = nextKey;
    _say(null);
    setState(() => _removing.add(doc.id));
    try {
      if (next != null) await _setKey(next);
      try {
        await repo.deletePhoto(dogId, doc.id);
      } catch (e) {
        if (next == null) rethrow;
        // The key moved but the photo stayed: say both, never just "didn't
        // save" over a key that did change (L10), and why when the server
        // said, since trying again would fail the same way.
        _set(() => _removing.remove(doc.id));
        if (mounted) _reload();
        final why = switch (e) {
          PhotoKeptException(reason: PhotoKeptReason.keyPhoto) => keyFirst,
          PhotoKeptException() => tooFew,
          PhotoNotAllowedException(:final message) => message,
          _ => 'Try removing it again.',
        };
        _warn('Another photo is the key photo now, but this one wasn’t '
            'removed. $why');
        return;
      }
    } on PhotoKeptException catch (e) {
      _set(() => _removing.remove(doc.id));
      _warn(e.reason == PhotoKeptReason.keyPhoto ? keyFirst : tooFew);
      return;
    } on PhotoNotAllowedException catch (e) {
      _set(() => _removing.remove(doc.id));
      _warn(e.message);
      return;
    } catch (_) {
      _set(() => _removing.remove(doc.id));
      _warn("That didn't save. Try again.");
      return;
    }
    _set(() {
      _removing.remove(doc.id);
      _gone.add(doc.id);
    });
    if (!mounted) return;
    _reload();
    _say('Photo removed.');
  }

  /// The largest frame of [bytes]' orientation centred on the dog's face
  /// (ADR-0025), or the middle when the phone finds none.
  Future<KeyFrame?> _defaultFrame(Uint8List bytes) async {
    final size = jpegSize(bytes);
    if (size == null) return null;
    final face = (await ref.read(dogVisionProvider).check(bytes)).face;
    return KeyFrame.around(size.width, size.height,
        focusX: face?.x ?? 0.5, focusY: face?.y ?? 0.5);
  }

  Future<Uint8List> _bytesOf(DogPhotoDoc doc) async {
    final bytes = await ref.read(photoBytesProvider)(doc);
    if (bytes == null) throw StateError('No bytes for photo ${doc.id}');
    return bytes;
  }

  /// Makes [doc] the key photo, with the frame it already has.
  Future<void> _setKey(DogPhotoDoc doc) async {
    final repo = ref.read(dogRepositoryProvider);
    final bytes = await _bytesOf(doc);
    final frame = doc.frame ?? await _defaultFrame(bytes);
    if (frame == null) throw StateError('No frame for photo ${doc.id}');
    await repo.setKeyPhoto(_dog.id,
        photoId: doc.id, photo: bytes, frame: frame);
    _container.read(pinCacheProvider).changed(_dog.id);
    // The KEY mark moves now, not when the dog's record next arrives.
    _set(() => _keyId = doc.id);
  }

  /// Runs a key-photo or framing write, saying so if it fails.
  Future<void> _write(Future<void> Function() write) async {
    try {
      // Sends a photo: a slow uplink gets longer than the usual limit.
      await whileBusy(context, write, limit: const Duration(minutes: 2));
      if (mounted) _reload();
    } on PhotoNotAllowedException catch (e) {
      _warn(e.message);
    } catch (_) {
      _warn("That didn't save. Try again.");
    }
  }

  /// Frames [doc], any photo. The key photo's hero is cut again with it.
  Future<void> _frame(DogPhotoDoc doc, {required bool isKey}) async {
    final Uint8List bytes;
    final KeyFrame? fallback;
    try {
      bytes = await whileBusy(context, () => _bytesOf(doc));
      fallback = await _defaultFrame(bytes);
    } catch (_) {
      _warn("Sorry, we couldn't open that photo. Try again.");
      return;
    }
    if (fallback == null || !mounted) return;
    final frame = await showKeyPhotoFramer(context,
        bytes: bytes,
        // A dog from before every photo had a frame has only the key's.
        initial: doc.frame ?? (isKey ? _dog.keyFrame : null) ?? fallback,
        fallback: fallback);
    if (frame == null || !mounted) return;
    final repo = ref.read(dogRepositoryProvider);
    await _write(() async {
      if (!isKey) {
        await repo.setPhotoFrame(_dog.id, photoId: doc.id, frame: frame);
        return;
      }
      await repo.setKeyPhoto(_dog.id,
          photoId: doc.id, photo: bytes, frame: frame);
      _container.read(pinCacheProvider).changed(_dog.id);
    });
  }

  Future<void> _actions(DogPhotoDoc doc, {required bool isKey}) async {
    _say(null);
    final action = await showSpringSheet<_PhotoAction>(
      context: context,
      builder: (context, scroll) => _PhotoActionSheet(
        scroll: scroll,
        isKey: isKey,
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case _PhotoAction.makeKey:
        await _write(() => _setKey(doc));
      case _PhotoAction.frame:
        await _frame(doc, isKey: isKey);
      case _PhotoAction.remove:
        await _remove(doc, isKey: isKey);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    _dog = watchDogForPage(ref, widget.dog.id).value ?? widget.dog;
    if (_keyId == _dog.primaryPhotoId) _keyId = null;
    final listed = ref.watch(dogPhotosProvider(widget.dog.id)).value;
    if (!identical(listed, _listSeen)) {
      // A new list: added photos are in it now (or held for review), and
      // removed ones gone from it.
      _listSeen = listed;
      _uploads.removeWhere((u) =>
          u.state == _UploadState.done && !identical(u.doneWith, listed));
      _gone.retainWhere((id) => listed?.any((d) => d.id == id) ?? false);
    }
    final photos = [
      for (final doc in listed ?? const <DogPhotoDoc>[])
        // Nose photos stored before 2026-11-13 stay out of the gallery.
        if (doc.type != 'nose' && !_gone.contains(doc.id)) doc,
    ];
    // The key photo leads. Dogs from before key photos: the first one.
    final keyId = _keyId ?? _dog.primaryPhotoId;
    final keyAt = photos.indexWhere((d) => d.id == keyId);
    if (keyAt > 0) photos.insert(0, photos.removeAt(keyAt));
    _shown = List.unmodifiable(photos);
    final notice = _notice;
    final small = theme.textTheme.bodySmall
        ?.copyWith(color: t.inkMuted, height: 1.4);

    return ReadApart(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Heading(Text('PHOTOS',
            style: theme.textTheme.labelSmall?.copyWith(color: t.inkMuted))),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            // Before the list arrives: a placeholder in each slot, never a
            // blank sheet (sb31).
            if (listed == null)
              for (var i = 0; i < kMinDogPhotos; i++)
                _PhotoSlot(key: Key('edit-photo-loading-$i')),
            for (var i = 0; i < photos.length; i++)
              _PhotoTile(
                key: Key('edit-photo-${photos[i].id}'),
                doc: photos[i],
                number: i + 1,
                busy: _removing.contains(photos[i].id),
                onTap: () => _actions(photos[i], isKey: i == 0),
              ),
            for (final u in _uploads)
              _UploadTile(
                key: Key('upload-${u.n}'),
                upload: u,
                onRetry: () => _retry(u),
                onDiscard: () => _discard(u),
              ),
            Semantics(
              button: true,
              label: 'Add photo',
              child: InkWell(
                key: const Key('add-photo'),
                onTap: listed == null ? null : _add,
                child: Container(
                  width: _PhotoTile.size,
                  height: _PhotoTile.size,
                  decoration: BoxDecoration(
                    border: Border.all(color: t.rule, width: 1.5),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Icon(PhosphorIcons.camera(), color: t.ink),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Tap a photo to frame it, make it the key photo or remove it. '
          'Photo changes save straight away.',
          style: small,
        ),
        if (notice != null) ...[
          const SizedBox(height: 6),
          Announced(Text(notice,
              key: const Key('photo-notice'),
              style: theme.textTheme.bodyMedium?.copyWith(color: t.ink))),
        ],
      ],
    ));
  }
}

class _PhotoTile extends StatefulWidget {
  const _PhotoTile(
      {super.key,
      required this.doc,
      required this.number,
      required this.onTap,
      this.busy = false});

  static const size = 76.0;

  final DogPhotoDoc doc;

  /// 1 is the key photo.
  final int number;
  bool get isKey => number == 1;
  final VoidCallback onTap;

  /// Being removed: dimmed, with a spinner, and taps wait.
  final bool busy;

  @override
  State<_PhotoTile> createState() => _PhotoTileState();
}

class _PhotoTileState extends State<_PhotoTile> {
  /// Decoded once per tile; a tile is one photo (its key is the id).
  late final Uint8List? _bytes = switch (widget.doc.inlineData) {
    final String inline => base64Decode(inline),
    null => null,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final broken = ColoredBox(
      color: t.skeleton,
      child: Icon(PhosphorIcons.imageBroken(), color: t.inkMuted),
    );
    final bytes = _bytes;
    final path = widget.doc.storagePath;
    final url = path == null || !kSupabase ? null : dogPhotoUrl(path);
    const decode = 240;
    return Semantics(
      button: true,
      label: widget.isKey ? 'Key photo' : 'Photo ${widget.number}',
      child: InkWell(
        onTap: widget.busy ? null : widget.onTap,
        child: SizedBox(
          width: _PhotoTile.size,
          height: _PhotoTile.size,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Under the photo until it paints: never a blank slot.
                ColoredBox(color: t.skeleton),
                if (bytes != null)
                  Image.memory(bytes,
                      fit: BoxFit.cover,
                      cacheWidth: decode,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => broken)
                else if (url != null)
                  // The profile gallery's own size, so the photo it already
                  // loaded is reused, not fetched again (sb31).
                  Image.network(url,
                      fit: BoxFit.cover,
                      cacheWidth: decodeWidth(context),
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => broken)
                else
                  broken,
                if (widget.isKey)
                  Align(
                    alignment: Alignment.bottomLeft,
                    child: ColoredBox(
                      color: Colors.black54,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text('KEY',
                            semanticsLabel: '',
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: Colors.white)),
                      ),
                    ),
                  ),
                if (widget.busy) const _Working(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A photo's slot while the list loads.
class _PhotoSlot extends StatelessWidget {
  const _PhotoSlot({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading photo',
        child: Container(
          width: _PhotoTile.size,
          height: _PhotoTile.size,
          decoration: BoxDecoration(
            color: context.snout.skeleton,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      );
}

/// Dims a tile with a spinner while its change is on its way.
class _Working extends StatelessWidget {
  const _Working();

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: Colors.black45,
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
                strokeWidth: 2.5, color: Colors.white),
          ),
        ),
      );
}

/// A photo being added (sb31): the picked image at once, under a spinner
/// while it checks and uploads; on failure, why, with Retry (or Remove when
/// trying again can't help) and an x to drop it.
class _UploadTile extends StatelessWidget {
  const _UploadTile(
      {super.key,
      required this.upload,
      required this.onRetry,
      required this.onDiscard});

  final _Upload upload;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final u = upload;
    final failed = u.state == _UploadState.failed;
    final white = theme.textTheme.labelSmall?.copyWith(color: Colors.white);
    return Semantics(
      label: switch (u.state) {
        _UploadState.failed =>
          u.canRetry ? 'Photo did not upload. Retry' : 'Photo refused. Remove',
        _UploadState.done => 'Photo',
        _ => 'Uploading photo',
      },
      button: failed,
      child: SizedBox(
        width: _PhotoTile.size,
        height: _PhotoTile.size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: t.skeleton),
              Image.memory(u.bytes,
                  fit: BoxFit.cover, cacheWidth: 240, gaplessPlayback: true),
              if (u.busy) const _Working(),
              if (failed)
                Material(
                  color: Colors.black54,
                  child: InkWell(
                    key: Key('upload-${u.canRetry ? 'retry' : 'remove'}-${u.n}'),
                    onTap: u.canRetry ? onRetry : onDiscard,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                            u.canRetry
                                ? PhosphorIcons.arrowClockwise()
                                : PhosphorIcons.warning(),
                            color: Colors.white,
                            size: 20),
                        const SizedBox(height: 2),
                        Text(u.canRetry ? 'Retry' : 'Remove', style: white),
                      ],
                    ),
                  ),
                ),
              if (failed && u.canRetry)
                Align(
                  alignment: Alignment.topRight,
                  child: Semantics(
                    button: true,
                    label: 'Drop this photo',
                    child: InkWell(
                      key: Key('upload-discard-${u.n}'),
                      onTap: onDiscard,
                      // The mark stays small; the corner around it is the
                      // target, or a near miss would send the photo again.
                      // Not a full 44: that would lie over Retry in the middle.
                      child: SizedBox.square(
                        dimension: 28,
                        child: Align(
                          alignment: Alignment.topRight,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(PhosphorIcons.x(),
                                color: Colors.white, size: 14),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What can be done with one photo.
class _PhotoActionSheet extends StatelessWidget {
  const _PhotoActionSheet({required this.scroll, required this.isKey});

  final ScrollController scroll;
  final bool isKey;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    void pick(_PhotoAction a) => Navigator.of(context).pop(a);
    return ListView(
      controller: scroll,
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
      children: [
        if (!isKey)
          ListTile(
            key: const Key('photo-make-key'),
            leading: Icon(PhosphorIcons.checkCircle()),
            title: const Text('Make key photo'),
            onTap: () => pick(_PhotoAction.makeKey),
          ),
        ListTile(
          key: const Key('photo-frame'),
          leading: Icon(PhosphorIcons.crosshair()),
          title: const Text('Frame'),
          onTap: () => pick(_PhotoAction.frame),
        ),
        ListTile(
          key: const Key('remove-photo'),
          leading: Icon(PhosphorIcons.trash(), color: t.redPencil),
          title: Text('Remove photo', style: TextStyle(color: t.redPencil)),
          onTap: () => pick(_PhotoAction.remove),
        ),
      ],
    );
  }
}

/// Add photo's two ways in (sb26): the camera or the photo library.
class _PhotoSourceSheet extends StatelessWidget {
  const _PhotoSourceSheet({required this.scroll});

  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    return ListView(
      controller: scroll,
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
      children: [
        ListTile(
          key: const Key('add-photo-camera'),
          leading: Icon(PhosphorIcons.camera()),
          title: const Text('Take a photo'),
          onTap: () => Navigator.of(context).pop(ImageSource.camera),
        ),
        ListTile(
          key: const Key('add-photo-library'),
          leading: Icon(PhosphorIcons.images()),
          title: const Text('Choose from library'),
          onTap: () => Navigator.of(context).pop(ImageSource.gallery),
        ),
      ],
    );
  }
}

/// Asked before adding a photo Apple Vision flagged (sb26).
class AddFlaggedPhotoDialog extends StatelessWidget {
  const AddFlaggedPhotoDialog(
      {required this.tags, required this.count, super.key});

  final List<String> tags;
  final int count;

  @override
  Widget build(BuildContext context) {
    final one = count == 1;
    return AlertDialog(
      scrollable: true,
      title: Text(one ? 'Add this photo?' : 'Add these photos?'),
      content: Text(one
          ? 'It may not show the dog clearly (${tags.first}). '
              'People know a dog by its photos, so clear ones help.'
          : '${tags.length} of them may not show the dog clearly '
              '(${tags.toSet().join(', ')}). People know a dog by its '
              'photos, so clear ones help.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Add anyway'),
        ),
      ],
    );
  }
}

/// Asked before a photo is removed (sb26).
class RemovePhotoDialog extends StatelessWidget {
  const RemovePhotoDialog(
      {required this.dogName, required this.isKey, super.key});

  final String dogName;
  final bool isKey;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return AlertDialog(
      scrollable: true,
      title: const Text('Remove this photo?'),
      content: Text([
        "It goes from $dogName's page.",
        if (isKey) 'The next photo becomes the key photo.',
      ].join(' ')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const Key('remove-photo-confirm'),
          style: TextButton.styleFrom(foregroundColor: t.redPencil),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Remove'),
        ),
      ],
    );
  }
}
