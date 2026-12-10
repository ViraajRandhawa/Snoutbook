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
import '../../../core/motion/haptics.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/busy.dart';
import '../../../core/widgets/key_photo_framer.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../data/ai_client/ai_client.dart'
    show PhotoKeptException, PhotoKeptReason, PhotoNotAllowedException;
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../auth/application/auth_controller.dart';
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

  String? _notice;

  void _say(String? text) {
    if (mounted) setState(() => _notice = text);
  }

  void _warn(String text) {
    Haptics.warning();
    _say(text);
  }

  void _reload() {
    ref.invalidate(dogByIdProvider(_dog.id));
    ref.invalidate(dogPhotosProvider(_dog.id));
  }

  /// Camera or library, up to [kMaxDogPhotos] in all, with the wizard's check
  /// (Apple Vision: a dog, big and sharp enough). A photo it flags is asked
  /// about, not refused, as in the wizard; the AI service's own gate decides
  /// whether scans can use it.
  Future<void> _add() async {
    final me = ref.read(currentUserProvider);
    if (me == null) return;
    _say(null);
    final room = kMaxDogPhotos - _shown.length;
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
    if (source == ImageSource.camera) {
      final bytes = await ref.read(imageCaptureProvider)(ImageSource.camera);
      if (bytes != null) picked.add(bytes);
    } else {
      await for (final bytes in ref.read(galleryPickProvider)(room)) {
        picked.add(bytes);
      }
    }
    if (picked.isEmpty || !mounted) return;

    final vision = ref.read(dogVisionProvider);
    final tags = [
      for (final bytes in picked)
        ?photoCheckTag((await vision.check(bytes)).verdict),
    ];
    if (!mounted) return;
    if (tags.isNotEmpty) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) =>
            AddFlaggedPhotoDialog(tags: tags, count: picked.length),
      );
      if (go != true || !mounted) return;
    }
    final repo = ref.read(dogRepositoryProvider);
    try {
      final held = await whileBusy(
          context,
          () => repo.addBodyPhotos(_dog.id, picked.take(room).toList(),
              uploadedBy: me.uid));
      if (held > 0) {
        _say(held == 1
            ? 'One photo is waiting for a quick review before it shows.'
            : '$held photos are waiting for a quick review before they show.');
      }
    } on PhotoTooLargeException {
      _warn('That photo is too large. Try another one.');
      return;
    } on PhotoNotAllowedException catch (e) {
      _warn(e.message);
      if (mounted) _reload(); // any before it saved
      return;
    } catch (_) {
      _warn("That didn't save. Try again.");
      return;
    }
    if (mounted) _reload();
  }

  /// Asks first, then the AI service deletes the photo, its Storage object and
  /// its vector. A dog keeps [kMinDogPhotos]. Removing the key photo makes
  /// the next photo the key first (its hero and map thumbnail are cut here,
  /// on the phone), then removes it.
  Future<void> _remove(DogPhotoDoc doc, {required bool isKey}) async {
    final tooFew = '${_dog.name} needs at least $kMinDogPhotos photos. '
        'Add one before you remove one.';
    const keyFirst = 'Make another photo the key photo first.';
    if (_shown.length <= kMinDogPhotos) {
      _warn(tooFew);
      return;
    }
    DogPhotoDoc? nextKey;
    if (isKey) {
      for (final other in _shown) {
        if (other.id != doc.id) {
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

    final repo = ref.read(dogRepositoryProvider);
    final next = nextKey;
    try {
      await whileBusy(context, () async {
        if (next != null) await _setKey(next);
        await repo.deletePhoto(_dog.id, doc.id);
      });
    } on PhotoKeptException catch (e) {
      _warn(e.reason == PhotoKeptReason.keyPhoto ? keyFirst : tooFew);
      return;
    } on PhotoNotAllowedException catch (e) {
      _warn(e.message);
      return;
    } catch (_) {
      _warn("That didn't save. Try again.");
      return;
    }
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
  }

  /// Runs a key-photo or framing write, saying so if it fails.
  Future<void> _write(Future<void> Function() write) async {
    try {
      await whileBusy(context, write);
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
    await _write(() => isKey
        ? repo.setKeyPhoto(_dog.id, photoId: doc.id, photo: bytes, frame: frame)
        : repo.setPhotoFrame(_dog.id, photoId: doc.id, frame: frame));
  }

  Future<void> _actions(DogPhotoDoc doc, {required bool isKey}) async {
    _say(null);
    final action = await showSpringSheet<_PhotoAction>(
      context: context,
      builder: (context, scroll) => _PhotoActionSheet(
        scroll: scroll,
        isKey: isKey,
        // Only inline photos show their own frame; elsewhere framing changes
        // just the key photo's thumbnail.
        canFrame: isKey || doc.inlineData != null,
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
    final photos = [
      for (final doc
          in ref.watch(dogPhotosProvider(widget.dog.id)).value ??
              const <DogPhotoDoc>[])
        // Nose photos stored before 2026-11-13 stay out of the gallery.
        if (doc.type != 'nose') doc,
    ];
    // The key photo leads. Dogs from before key photos: the first one.
    final keyAt = photos.indexWhere((d) => d.id == _dog.primaryPhotoId);
    if (keyAt > 0) photos.insert(0, photos.removeAt(keyAt));
    _shown = List.unmodifiable(photos);
    final notice = _notice;
    final small = theme.textTheme.bodySmall
        ?.copyWith(color: t.inkMuted, height: 1.4);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('PHOTOS',
            style: theme.textTheme.labelSmall?.copyWith(color: t.inkMuted)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < photos.length; i++)
              _PhotoTile(
                key: Key('edit-photo-${photos[i].id}'),
                doc: photos[i],
                isKey: i == 0,
                onTap: () => _actions(photos[i], isKey: i == 0),
              ),
            Semantics(
              button: true,
              label: 'Add photo',
              child: InkWell(
                key: const Key('add-photo'),
                onTap: _add,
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
          Text(notice,
              key: const Key('photo-notice'),
              style: theme.textTheme.bodyMedium?.copyWith(color: t.ink)),
        ],
      ],
    );
  }
}

class _PhotoTile extends StatefulWidget {
  const _PhotoTile(
      {super.key,
      required this.doc,
      required this.isKey,
      required this.onTap});

  static const size = 76.0;

  final DogPhotoDoc doc;
  final bool isKey;
  final VoidCallback onTap;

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
      label: widget.isKey ? 'Key photo' : 'Photo',
      child: InkWell(
        onTap: widget.onTap,
        child: SizedBox(
          width: _PhotoTile.size,
          height: _PhotoTile.size,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (bytes != null)
                  Image.memory(bytes,
                      fit: BoxFit.cover,
                      cacheWidth: decode,
                      errorBuilder: (_, _, _) => broken)
                else if (url != null)
                  Image.network(url,
                      fit: BoxFit.cover,
                      cacheWidth: decode,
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
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: Colors.white)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What can be done with one photo.
class _PhotoActionSheet extends StatelessWidget {
  const _PhotoActionSheet(
      {required this.scroll, required this.isKey, required this.canFrame});

  final ScrollController scroll;
  final bool isKey;
  final bool canFrame;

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
        if (canFrame)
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
      title: Text(one ? 'Add this photo?' : 'Add these photos?'),
      content: Text(one
          ? 'It may not show the dog clearly (${tags.first}). '
              'Scans match best on clear photos.'
          : '${tags.length} of them may not show the dog clearly '
              '(${tags.toSet().join(', ')}). Scans match best on clear photos.'),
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
      title: const Text('Remove this photo?'),
      content: Text([
        "It goes from $dogName's page, and scans stop matching it.",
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
