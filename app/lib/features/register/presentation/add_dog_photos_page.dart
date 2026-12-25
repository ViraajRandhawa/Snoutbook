import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/camera/camera_shot.dart';
import '../../../core/camera/dog_camera_page.dart';
import '../../../core/camera/dog_library.dart';
import '../../../core/camera/snout_camera.dart'
    show CameraWords, confirmDiscardDog, narrowBar, showTooFewPhotos;
import '../../../core/icons/phosphor_icons.dart';
import '../../../core/images/pick_failed.dart';
import '../../../core/images/same_photo.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/theme/notebook_type.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/notebook/notebook_paper.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../core/widgets/notebook/tape.dart';

/// Copy for the first page of Add dog (M2).
abstract final class AddDogPhotosWords {
  static const title = 'Add dog';
  static const cancel = 'Cancel';
  static const heading = 'Add 2 photos';
  static const subtitle =
      'Different angles help people tell this dog apart. Add up to 5.';
  static const takePhoto = 'Take photo';
  static const library = 'Library';
  static const photosLabel = 'PHOTOS';
  static const optional = 'Optional';
  static const keyTag = 'KEY';
  static const next = 'Next';
  static const makeKey = 'Make key';
  static const remove = 'Remove';
}

/// First page of Add dog (M2): hand-drawn notebook picker offering "Take photo"
/// (existing [DogCameraPage]) and "Library" (phone's own multi-select picker),
/// five taped/dashed slots, key/remove sheet, counter, and highlighter "Next".
///
/// Matches the opener contract of `DogAlbumPage` (`initial`, `onNext`,
/// `onCancel`, `onChanged`) so everything after Next stays unchanged.
class AddDogPhotosPage extends ConsumerStatefulWidget {
  const AddDogPhotosPage({
    required this.onNext,
    required this.onCancel,
    this.initial = const [],
    this.onChanged,
    super.key,
  });

  final List<CameraShot> initial;
  final ValueChanged<List<CameraShot>> onNext;
  final VoidCallback onCancel;
  final ValueChanged<List<CameraShot>>? onChanged;

  @override
  ConsumerState<AddDogPhotosPage> createState() => _AddDogPhotosPageState();
}

class _AddDogPhotosPageState extends ConsumerState<AddDogPhotosPage> {
  late List<CameraShot> _shots = List.of(widget.initial);
  bool _picking = false;

  bool get _full => _shots.length >= kMaxDogPhotos;
  bool get _enough => _shots.length >= kMinDogPhotos;
  bool get _holdsNewPhotos => _shots.any((s) => !widget.initial.contains(s));

  void _set(List<CameraShot> shots) {
    setState(() => _shots = shots);
    widget.onChanged?.call(List.unmodifiable(shots));
  }

  Future<void> _openCamera() async {
    if (_full) {
      Haptics.warning();
      return;
    }
    Haptics.light();
    final (:shots, :next) = await openDogCamera(
      context,
      initial: _shots,
      onChanged: widget.onChanged,
    );
    if (!mounted) return;
    setState(() => _shots = List.of(shots));
    if (next && shots.length >= kMinDogPhotos) {
      widget.onNext(List.unmodifiable(shots));
    }
  }

  Future<void> _pickFromLibrary() async {
    if (_picking) return;
    if (_full) {
      Haptics.warning();
      return;
    }
    Haptics.light();
    setState(() => _picking = true);
    var repeats = 0;
    try {
      final remaining = kMaxDogPhotos - _shots.length;
      await for (final shot in ref.read(dogLibraryProvider).pick(remaining)) {
        if (!mounted || _full) break;
        // The same photo twice is one angle, not two.
        if (_shots.any((s) => samePhoto(s.bytes, shot.bytes))) {
          repeats++;
          continue;
        }
        _set([..._shots, shot]);
      }
      if (repeats > 0) {
        _say(repeatedPhotosText(repeats));
      }
    } on Object catch (e) {
      // Photos turned off for Snoutbook, most likely: say so, not nothing.
      Haptics.warning();
      _say(pickFailedText(e));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _tapPhoto(int index) async {
    if (index < 0 || index >= _shots.length) return;
    Haptics.selection();
    final action = await showCupertinoModalPopup<String>(
      context: context,
      builder: (context) => CupertinoActionSheet(
        actions: [
          if (index > 0)
            CupertinoActionSheetAction(
              key: const Key('add-dog-photo-make-key'),
              onPressed: () => Navigator.of(context).pop('key'),
              child: const Text(AddDogPhotosWords.makeKey),
            ),
          CupertinoActionSheetAction(
            key: const Key('add-dog-photo-remove'),
            isDestructiveAction: true,
            onPressed: () => Navigator.of(context).pop('remove'),
            child: const Text(AddDogPhotosWords.remove),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(AddDogPhotosWords.cancel),
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'key':
        Haptics.selection();
        _set(makeKey(_shots, index));
      case 'remove':
        Haptics.selection();
        _set([..._shots]..removeAt(index));
    }
  }

  Future<void> _cancel() async {
    if (_holdsNewPhotos && !await confirmDiscardDog(context)) return;
    if (mounted) widget.onCancel();
  }

  void _next() {
    if (!_enough) return;
    Haptics.light();
    widget.onNext(List.unmodifiable(_shots));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !_holdsNewPhotos,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_cancel());
      },
      child: NotebookPaper(
        child: Scaffold(
          appBar: narrowBar(AppBar(
            automaticallyImplyLeading: false,
            leadingWidth: 96,
            leading: TextButton(
              key: const Key('add-dog-cancel'),
              onPressed: _cancel,
              child: const Text(AddDogPhotosWords.cancel),
            ),
            centerTitle: true,
            title: Text(AddDogPhotosWords.title, style: notebookNavTitle(t)),
          )),
          body: SafeArea(
            top: false,
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    child: ReadApart(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Heading(Text(
                          AddDogPhotosWords.heading,
                          style: text.headlineLarge,
                        )),
                        const SizedBox(height: 8),
                        Text(
                          AddDogPhotosWords.subtitle,
                          style: text.bodySmall?.copyWith(color: t.inkMuted),
                        ),
                        const SizedBox(height: 20),
                        // As high as each other, also when one label wraps.
                        IntrinsicHeight(
                          child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: _ChoiceTile(
                                key: const Key('add-dog-take-photo'),
                                seed: 'choice-camera',
                                icon: PhosphorIcons.camera(),
                                label: AddDogPhotosWords.takePhoto,
                                disabled: _full,
                                onTap: () => unawaited(_openCamera()),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _ChoiceTile(
                                key: const Key('add-dog-library'),
                                seed: 'choice-library',
                                icon: PhosphorIcons.images(),
                                label: AddDogPhotosWords.library,
                                disabled: _full || _picking,
                                onTap: () => unawaited(_pickFromLibrary()),
                              ),
                            ),
                          ],
                          ),
                        ),
                        const SizedBox(height: 24),
                        Row(
                          children: [
                            Text(
                              AddDogPhotosWords.photosLabel,
                              style:
                                  text.labelSmall?.copyWith(color: t.inkMuted),
                            ),
                            const Spacer(),
                            Text(
                              '${_shots.length} / $kMaxDogPhotos',
                              key: const Key('add-dog-counter'),
                              style: notebookData(t),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _SlotRow(
                          indices: const [0, 1, 2],
                          shots: _shots,
                          onTapFilled: (i) => unawaited(_tapPhoto(i)),
                        ),
                        const SizedBox(height: 18),
                        _SlotRow(
                          indices: const [3, 4],
                          shots: _shots,
                          onTapFilled: (i) => unawaited(_tapPhoto(i)),
                        ),
                      ],
                    )),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: SizedBox(
                    width: double.infinity,
                    // Dimmed below two photos, but a tap says what's missing.
                    child: MergeSemantics(
                      child: Semantics(
                        hint: _enough ? null : CameraWords.tooFew(_shots.length),
                        child: Opacity(
                          opacity: _enough ? 1 : 0.4,
                          child: FilledButton(
                            key: const Key('add-dog-next'),
                            onPressed: _enough
                                ? _next
                                : () => showTooFewPhotos(context, _shots.length),
                            child: const Text(AddDogPhotosWords.next),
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
      ),
    );
  }
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.seed,
    required this.icon,
    required this.label,
    required this.disabled,
    required this.onTap,
    super.key,
  });

  final String seed;
  final IconData icon;
  final String label;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final fg = disabled ? t.inkMuted : t.ink;
    return Semantics(
      button: true,
      enabled: !disabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: PencilBorder(
          seed: seed,
          shape: PencilShape.rect,
          radius: 12,
          width: 1.6,
          amp: 1.1,
          color: fg,
          fill: disabled ? t.paper : t.raised,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 28, color: fg),
              const SizedBox(height: 8),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SlotRow extends StatelessWidget {
  const _SlotRow({
    required this.indices,
    required this.shots,
    required this.onTapFilled,
  });

  final List<int> indices;
  final List<CameraShot> shots;
  final ValueChanged<int> onTapFilled;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var col = 0; col < 3; col++) ...[
          if (col > 0) const SizedBox(width: 12),
          Expanded(
            child: col < indices.length
                ? AspectRatio(
                    aspectRatio: 4 / 5,
                    child: indices[col] < shots.length
                        ? _FilledSlot(
                            key: ValueKey('add-dog-slot-${indices[col]}'),
                            index: indices[col],
                            shot: shots[indices[col]],
                            onTap: () => onTapFilled(indices[col]),
                          )
                        : _EmptySlot(
                            key: ValueKey('add-dog-slot-${indices[col]}'),
                            index: indices[col],
                          ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ],
    );
  }
}

class _FilledSlot extends StatelessWidget {
  const _FilledSlot({
    required this.index,
    required this.shot,
    required this.onTap,
    super.key,
  });

  final int index;
  final CameraShot shot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final isKey = index == 0;
    final tilt = (index.isEven ? -1.5 : 1.3) * math.pi / 180;
    return Semantics(
      button: true,
      label: isKey ? 'Key photo' : 'Photo ${index + 1}',
      hint: 'Shows the options',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            Positioned.fill(
              child: Transform.rotate(
                angle: tilt,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.mount,
                    boxShadow: [
                      BoxShadow(
                        color: t.ink.withValues(alpha: 0.22),
                        offset: const Offset(0, 2),
                        blurRadius: 5,
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: Image.memory(
                      shot.bytes,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: -8,
              child: isKey
                  ? const ExcludeSemantics(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Tape(
                          label: AddDogPhotosWords.keyTag,
                          height: 16,
                          degrees: -2,
                        ),
                      ),
                    )
                  : const Tape(width: 42, height: 12, degrees: 3),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptySlot extends StatelessWidget {
  const _EmptySlot({required this.index, super.key});

  final int index;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final optional = index >= kMinDogPhotos;
    return PencilBorder(
      seed: 'add-dog-empty-$index',
      shape: PencilShape.rect,
      radius: 6,
      width: 1.4,
      amp: 0.9,
      dash: const (6, 4),
      color: t.inkMuted,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: optional
              // Shrunk, never broken mid-word, when the text is large.
              ? FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    AddDogPhotosWords.optional,
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: t.inkMuted),
                  ),
                )
              : Text(
                  '${index + 1}',
                  style: notebookData(t, size: 14).copyWith(color: t.inkMuted),
                ),
        ),
      ),
    );
  }
}
