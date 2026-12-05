import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/images/dog_vision.dart';
import '../../../core/images/image_pipeline.dart';
import '../../../core/images/key_frame.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/breed_field.dart';
import '../../../core/widgets/notebook/highlighter.dart';
import '../../../core/widgets/notebook/notebook_objects.dart';
import '../../../core/widgets/choice_field.dart';
import '../../../core/widgets/key_photo_framer.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/breeds/breed_labels.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/map/map_pin.dart';
import '../../map/presentation/location_picker.dart';
import '../../map/presentation/map_share.dart';
import '../../shell/application/tab_reset.dart';
import '../../shell/presentation/main_shell.dart';
import '../application/photo_upload_queue.dart';
import '../application/register_controller.dart';
import '../application/register_wizard_controller.dart';

/// REGISTER WIZARD (S-07a–d, F-003): photos → details → confirm.
/// Nothing is written until the confirm step's single atomic batch, so backing
/// out at any point leaves zero public artifacts (AC2).
class RegisterScreen extends ConsumerWidget {
  const RegisterScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wizard = ref.watch(registerWizardProvider);
    final controller = ref.read(registerWizardProvider.notifier);
    final submitting = ref.watch(registerControllerProvider).isLoading;
    // Tapping Add dog again starts a fresh dog.
    ref.onTabReset(ShellTab.addDog, () => resetAddDog(ref));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Add a dog'),
        leading: BackButton(
          onPressed: () {
            if (wizard.step == WizardStep.photos) {
              // Abandon = discard (autoDispose clears the draft). On the Add
              // dog tab there is nothing to pop back to, so go to the scanner.
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/scan');
              }
            } else {
              controller.back();
            }
          },
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: _StepTrack(step: wizard.step),
            ),
            Expanded(
              child: switch (wizard.step) {
                WizardStep.photos => const _PhotosStep(),
                WizardStep.details => const _DetailsStep(),
                WizardStep.confirm => const _ConfirmStep(),
              },
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: wizard.step == WizardStep.confirm
              ? _SubmitButton(submitting: submitting)
              : FilledButton(
                  onPressed: wizard.canProceed ? controller.next : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: const Text('Next'),
                ),
        ),
      ),
    );
  }
}

/// The wizard's three steps as a notebook's section tabs: done ones ticked in
/// ink, the current one highlighted, the rest still to come. Then the step's
/// own heading.
class _StepTrack extends StatelessWidget {
  const _StepTrack({required this.step});

  final WizardStep step;

  static const _labels = ['Photos', 'Details', 'Check'];
  static const _headings = [
    'Show us the dog',
    'Tell us about them',
    'One last look',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final at = WizardStep.values.indexOf(step);
    final label = theme.textTheme.labelSmall;
    return Semantics(
      container: true,
      label: 'Step ${at + 1} of 3, ${_labels[at]}',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                for (var i = 0; i < _labels.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 3,
                          color: i <= at ? t.ink : t.rule,
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (i < at) ...[
                              Icon(PhosphorIcons.check(),
                                  size: 14, color: t.ink),
                              const SizedBox(width: 4),
                            ],
                            Flexible(
                              child: i == at
                                  ? HighlighterMark(
                                      child: Text(
                                          '${i + 1} ${_labels[i]}'.toUpperCase(),
                                          style: label?.copyWith(color: t.ink)),
                                    )
                                  : Text('${i + 1} ${_labels[i]}'.toUpperCase(),
                                      overflow: TextOverflow.ellipsis,
                                      style: label?.copyWith(
                                          color: i < at ? t.ink : t.inkMuted)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: AppSpace.m),
            Text(_headings[at], style: theme.textTheme.headlineSmall),
          ],
        ),
      ),
    );
  }
}

/// A section of the details page, the way a notebook entry is laid out: a
/// small capitals label over an ink rule, then its fields.
class _Section extends StatelessWidget {
  const _Section({required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(label.toUpperCase(),
                style: Theme.of(context)
                    .textTheme
                    .labelSmall
                    ?.copyWith(color: t.ink)),
          ),
          const SizedBox(height: 4),
          Container(height: 1, color: t.ink),
          const SizedBox(height: AppSpace.m),
          ...children,
        ],
      ),
    );
  }
}

/// [photo] at its frame's shape, as the profile will show it, taped into the
/// notebook. At most [maxHeight] tall.
class _FramedKey extends StatelessWidget {
  const _FramedKey({required this.photo, required this.frame, this.maxHeight = 260});

  final Uint8List photo;
  final KeyFrame? frame;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final size = jpegSize(photo);
    final f = frame;
    final aspect = size == null || f == null
        ? 4 / 3
        : f.w * size.width / (f.h * size.height);
    return Center(
      child: TapedPhoto(
        photo: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: AspectRatio(
            aspectRatio: aspect,
            child: FramedPhoto(bytes: photo, frame: f),
          ),
        ),
      ),
    );
  }
}

class _SubmitButton extends ConsumerStatefulWidget {
  const _SubmitButton({required this.submitting});

  final bool submitting;

  @override
  ConsumerState<_SubmitButton> createState() => _SubmitButtonState();
}

class _SubmitButtonState extends ConsumerState<_SubmitButton> {
  /// Set before the first await so a fast second tap does nothing.
  bool _tapped = false;

  Future<void> _submit() async {
    if (_tapped) return;
    _tapped = true;
    // After a success the button stays off until the fresh form replaces it:
    // a tap in between would read the new, empty draft.
    final done = await _register();
    if (!done && mounted) setState(() => _tapped = false);
  }

  /// True once the dog is registered.
  Future<bool> _register() async {
    final wizard = ref.read(registerWizardProvider);
    if (wizard.step != WizardStep.confirm) return false;
    // Taken now: a successful register resets the wizard, which rebuilds this
    // screen on its first step.
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.maybeOf(context);
    final draft = wizard.toDraft();
    try {
      final id =
          await ref.read(registerControllerProvider.notifier).submit(draft);
      final name = draft.details.name;
      final saved = ref.read(registerProgressProvider);
      final missing = saved != null && saved.saved < saved.total;
      messenger.showSnackBar(
        SnackBar(
          content: Text(missing
              ? '$name is registered, but only ${saved.saved} of '
                  '${saved.total} photos were saved. You can add the rest '
                  'from their profile.'
              : '$name is registered. Thank you!'),
        ),
      );
      // Add dog is a tab, so "My dogs" underneath and the new dog on top.
      if (router != null) {
        router.go('/my-dogs');
        unawaited(router.push('/dog/$id'));
      }
      return true;
    } catch (_) {
      // The error banner on the confirm step explains; the draft is intact and
      // this button is the retry (AC6).
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = widget.submitting || _tapped;
    return FilledButton.icon(
      onPressed: busy ? null : _submit,
      icon: Icon(PhosphorIcons.check()),
      label: Text(widget.submitting ? 'Registering…' : 'Register'),
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
    );
  }
}

// --- Step 1: photos (S-07a, composes F-004) --------------------------------

class _PhotosStep extends ConsumerWidget {
  const _PhotosStep();

  Future<void> _add(WidgetRef ref, ImageSource source) async {
    final bytes = await ref.read(imageCaptureProvider)(source);
    if (bytes != null) {
      ref.read(registerWizardProvider.notifier).addBodyPhoto(bytes);
    }
  }

  /// Frames photo [i]. Any photo can be framed; which one is the key photo
  /// is a separate choice.
  Future<void> _frame(BuildContext context, WidgetRef ref, int i) async {
    final wizard = ref.read(registerWizardProvider);
    final current = wizard.frameOf(i);
    final fallback = wizard.defaultFrameOf(i);
    if (current == null || fallback == null) return;
    final frame = await showKeyPhotoFramer(context,
        bytes: wizard.bodyPhotos[i], initial: current, fallback: fallback);
    if (frame != null && context.mounted) {
      ref.read(registerWizardProvider.notifier).setFrame(i, frame);
    }
  }

  /// Several photos from the library at once, up to the room left.
  Future<void> _addFromLibrary(WidgetRef ref) async {
    final room = WizardState.maxBodyPhotos -
        ref.read(registerWizardProvider).bodyPhotos.length;
    await for (final bytes in ref.read(galleryPickProvider)(room)) {
      if (!ref.context.mounted) return;
      ref.read(registerWizardProvider.notifier).addBodyPhoto(bytes);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final t = context.snout;
    final wizard = ref.watch(registerWizardProvider);
    final photos = wizard.bodyPhotos;
    final flagged = [
      for (var i = 0; i < photos.length; i++)
        if (wizard.checkOf(i)?.isRejection ?? false) i + 1,
    ];
    final muted =
        theme.textTheme.bodyMedium?.copyWith(color: t.inkMuted, height: 1.4);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      children: [
        Text('2 to 5 photos: the whole dog, the face, any markings.',
            style: muted),
        const SizedBox(height: AppSpace.m),
        if (photos.isEmpty)
          const _EmptyAlbum()
        else ...[
          Semantics(
            button: true,
            label: 'Key photo, as the profile shows it',
            hint: 'Frame it',
            child: GestureDetector(
              onTap: () => _frame(context, ref, wizard.keyIndex),
              child: _FramedKey(
                  photo: photos[wizard.keyIndex],
                  frame: wizard.effectiveKeyFrame),
            ),
          ),
          const SizedBox(height: AppSpace.s),
          _PhotoGrid(
            wizard: wizard,
            onRemove: (i) =>
                ref.read(registerWizardProvider.notifier).removeBodyPhoto(i),
            onFrame: (i) => _frame(context, ref, i),
            onMakeKey: (i) =>
                ref.read(registerWizardProvider.notifier).setKeyPhoto(i),
          ),
          const SizedBox(height: AppSpace.s),
          Text(
            photos.length > 1
                ? 'Tap a photo to frame it. The key photo is the one people '
                    'see first.'
                : 'Tap the photo to frame it.',
            style: muted,
          ),
          if (flagged.isNotEmpty) ...[
            const SizedBox(height: AppSpace.s),
            Text(
              flagged.length == 1
                  ? 'Photo ${flagged.single} may not show the dog clearly. '
                      'Keep it or swap it.'
                  : 'Photos ${flagged.join(', ')} may not show the dog '
                      'clearly. Keep them or swap them.',
              style: muted?.copyWith(color: t.redPencil),
            ),
          ],
        ],
        const SizedBox(height: AppSpace.m),
        if (photos.length < WizardState.maxBodyPhotos)
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _add(ref, ImageSource.camera),
                  icon: Icon(PhosphorIcons.camera()),
                  label: const Text('Camera'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _addFromLibrary(ref),
                  icon: Icon(PhosphorIcons.images()),
                  label: const Text('Gallery'),
                ),
              ),
            ],
          ),
        // F003-T6: duplicate-guard UI slot. Renders nothing until M3 wires
        // the real check (kDuplicateGuardEnabled).
      ],
    );
  }
}

/// The empty page before any photo: an album's four photo corners waiting
/// for one.
class _EmptyAlbum extends StatelessWidget {
  const _EmptyAlbum();

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return AspectRatio(
      aspectRatio: 4 / 3,
      child: CustomPaint(
        painter: _PhotoCornersPainter(color: t.ink, fill: t.raised),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(PhosphorIcons.dog(), size: 44, color: t.inkMuted),
              const SizedBox(height: 8),
              Text('Add a photo',
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: t.inkMuted)),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoCornersPainter extends CustomPainter {
  _PhotoCornersPainter({required this.color, required this.fill});

  final Color color;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = fill);
    final corner = Paint()..color = color;
    const c = 22.0;
    final w = size.width, h = size.height;
    for (final pts in [
      [Offset.zero, const Offset(c, 0), const Offset(0, c)],
      [Offset(w, 0), Offset(w - c, 0), Offset(w, c)],
      [Offset(0, h), Offset(c, h), Offset(0, h - c)],
      [Offset(w, h), Offset(w - c, h), Offset(w, h - c)],
    ]) {
      canvas.drawPath(Path()..addPolygon(pts, true), corner);
    }
  }

  @override
  bool shouldRepaint(_PhotoCornersPainter old) =>
      old.color != color || old.fill != fill;
}

String? _verdictLabel(DogCheck? check) => switch (check?.verdict) {
      DogVerdict.noDog => 'NO DOG?',
      DogVerdict.tooSmall => 'TOO SMALL',
      DogVerdict.tooBlurry => 'BLURRY',
      _ => null,
    };

/// Every photo, each as it's framed. Tapping a photo frames it; the strip
/// under it picks the key photo, a separate choice.
class _PhotoGrid extends StatelessWidget {
  const _PhotoGrid({
    required this.wizard,
    required this.onRemove,
    required this.onFrame,
    required this.onMakeKey,
  });

  final WizardState wizard;
  final void Function(int) onRemove;
  final void Function(int) onFrame;
  final void Function(int) onMakeKey;

  static const _strip = 40.0;

  @override
  Widget build(BuildContext context) {
    final photos = wizard.bodyPhotos;
    final t = context.snout;
    final label = Theme.of(context).textTheme.labelSmall;
    return LayoutBuilder(builder: (context, box) {
      final tile = (box.maxWidth - 16) / 3;
      return GridView(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          mainAxisExtent: tile + _strip,
        ),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          for (var i = 0; i < photos.length; i++)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Semantics(
                    container: true,
                    button: true,
                    label: [
                      'Photo ${i + 1}',
                      if (i == wizard.keyIndex) 'key photo',
                      if (_verdictLabel(wizard.checkOf(i)) case final v?)
                        v.toLowerCase().replaceAll('?', ''),
                    ].join(', '),
                    hint: 'Frame it',
                    child: GestureDetector(
                      onTap: () => onFrame(i),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: FramedPhoto(
                                bytes: photos[i], frame: wizard.frameOf(i)),
                          ),
                          if (i == wizard.keyIndex ||
                              _verdictLabel(wizard.checkOf(i)) != null)
                            IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: i == wizard.keyIndex
                                        ? t.ink
                                        : t.redPencil,
                                    width: i == wizard.keyIndex ? 2.5 : 1.5,
                                  ),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          if (_verdictLabel(wizard.checkOf(i)) case final v?)
                            Positioned(
                              left: 4,
                              bottom: 4,
                              child: ExcludeSemantics(
                                child: _TileTag(
                                    text: v, color: t.redPencil, label: label),
                              ),
                            ),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: _RemoveBadge(onTap: () => onRemove(i)),
                          ),
                          Positioned(
                            right: 4,
                            bottom: 4,
                            child: _UploadMark(bytes: photos[i]),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: _strip,
                  child: i == wizard.keyIndex
                      ? Center(
                          child: ExcludeSemantics(
                            child: _TileTag(
                                text: 'KEY', color: t.ink, label: label),
                          ),
                        )
                      : Semantics(
                          container: true,
                          button: true,
                          label: 'Make photo ${i + 1} the key photo',
                          excludeSemantics: true,
                          child: TextButton(
                            onPressed: () => onMakeKey(i),
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, _strip),
                            ),
                            child: const Text('Make key'),
                          ),
                        ),
                ),
              ],
            ),
        ],
      );
    });
  }
}

/// A photo's way to the server while the wizard is open (ADR-0045): a small
/// turning ring while it is sent, a tick once it is there, a crossed-out
/// Wi-Fi if it could not be (Register then sends it itself). Nothing where
/// no photo is sent early.
class _UploadMark extends ConsumerWidget {
  const _UploadMark({required this.bytes});

  final Uint8List bytes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(photoUploadChangesProvider);
    final status = ref.read(photoUploadQueueProvider).statusOf(bytes);
    if (status == null) return const SizedBox.shrink();
    final t = context.snout;
    final (Widget mark, String label) = switch (status) {
      PhotoUploadStatus.uploading || PhotoUploadStatus.retrying => (
          SizedBox.square(
            dimension: 12,
            child: CircularProgressIndicator(
                strokeWidth: 1.5, color: t.inkMuted),
          ),
          'Uploading',
        ),
      PhotoUploadStatus.done =>
        (Icon(PhosphorIcons.check(), size: 14, color: t.greenInk), 'Uploaded'),
      PhotoUploadStatus.failed => (
          Icon(PhosphorIcons.wifiSlash(), size: 14, color: t.inkMuted),
          'Will upload when you register',
        ),
    };
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Container(
        width: 20,
        height: 20,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: t.paper,
          borderRadius: BorderRadius.circular(2),
        ),
        child: mark,
      ),
    );
  }
}

class _TileTag extends StatelessWidget {
  const _TileTag(
      {required this.text, required this.color, required this.label});

  final String text;
  final Color color;
  final TextStyle? label;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 2),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(text,
          style: label?.copyWith(color: context.snout.onInk)),
    );
  }
}

class _RemoveBadge extends StatelessWidget {
  const _RemoveBadge({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.snout.ink,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(PhosphorIcons.x(), size: 16, color: context.snout.onInk),
        ),
      ),
    );
  }
}

// --- Step 2: details (S-07c) ------------------------------------------------

class _DetailsStep extends ConsumerWidget {
  const _DetailsStep();

  void _explainEarNotch(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('What’s an ear notch?'),
        content: const Text(
          'A small V-shaped cut in one ear. It means the dog was sterilised '
          'and vaccinated under an Animal Birth Control (ABC) programme.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wizard = ref.watch(registerWizardProvider);
    final controller = ref.read(registerWizardProvider.notifier);

    // Not a lazy list: the location picker holds its own state (the map,
    // a lookup on its way) and must not be dropped when scrolled away.
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section(label: 'The basics', children: [
        TextFormField(
          initialValue: wizard.name,
          textCapitalization: TextCapitalization.words,
          maxLength: 40,
          decoration: const InputDecoration(
            labelText: 'Name *',
            border: OutlineInputBorder(),
            counterText: '',
          ),
          onChanged: controller.setName,
        ),
        const SizedBox(height: AppSpace.m),
        ChoiceField(
          label: 'Street dog or pet? *',
          value: wizard.kind?.name ?? '',
          options: const {'street': 'Street dog', 'pet': 'Pet'},
          onChanged: (v) => controller.setKind(DogKind.parse(v)!),
        ),
        ]),
        if (wizard.kind != null)
          _Section(
            label:
                'Where ${wizard.name.trim().isEmpty ? 'the dog' : wizard.name.trim()} lives *',
            children: [
          LocationPicker(
            kind: wizard.kind!,
            dogName: wizard.name,
            initialAreaLabel: wizard.areaLabel,
            initialCity: wizard.city,
            initialCell: wizard.homeCell,
            onChanged: (p) => controller.setPlace(
              areaLabel: p.areaLabel,
              city: p.city,
              cell: p.cell,
              source: p.source,
              ready: p.ready,
            ),
          ),
        ]),
        // Round 7: its own card next to where the dog lives, not a line on
        // the summary.
        if (wizard.kind != null)
          _Section(label: 'On the map', children: [
            _MapSwitch(kind: wizard.kind!, value: wizard.onMap),
          ]),
        _Section(label: 'What they’re like', children: [
        ChoiceField(
          label: 'Sex',
          value: wizard.sex,
          options: const {
            'male': 'Male',
            'female': 'Female',
            'unknown': 'Unknown',
          },
          onChanged: controller.setSex,
        ),
        const SizedBox(height: AppSpace.m),
        ChoiceField(
          label: 'Age',
          value: wizard.ageBand,
          options: const {
            'puppy': 'Puppy',
            'adult': 'Adult',
            'senior': 'Senior',
            'unknown': 'Unknown',
          },
          onChanged: controller.setAgeBand,
        ),
        const SizedBox(height: AppSpace.m),
        ChoiceField(
          label: 'Ear notch (sterilised marker)',
          value: wizard.earNotch,
          options: const {'yes': 'Yes', 'no': 'No', 'unsure': 'Unsure'},
          onChanged: controller.setEarNotch,
          trailing: IconButton(
            tooltip: 'What’s this?',
            icon: Icon(PhosphorIcons.info(), size: 18),
            onPressed: () => _explainEarNotch(context),
          ),
        ),
        const SizedBox(height: AppSpace.m),
        ChoiceField(
          label: 'Collar',
          value: wizard.collar,
          options: const {'yes': 'Yes', 'no': 'No', 'unsure': 'Unsure'},
          onChanged: controller.setCollar,
        ),
        const SizedBox(height: AppSpace.m),
        // Pre-filled from the photos the wizard already has (F-009). The
        // request was fired on leaving the photos step, so by the time anyone
        // scrolls here it has usually landed — and if it hasn't, or failed,
        // this is just an empty optional field.
        BreedField(
          value: wizard.breedLabel,
          suggestedLabel: wizard.breedSuggestion?.label,
          loading: wizard.breedSuggestionLoading,
          photosUsed: wizard.breedSuggestion?.photosUsed,
          onChanged: controller.setBreedLabel,
        ),
        ]),
        _Section(label: 'Temperament', children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final tag in kTemperamentVocab)
              FilterChip(
                label: Text(_tagLabel(tag)),
                selected: wizard.temperamentTags.contains(tag),
                onSelected: (_) => controller.toggleTemperamentTag(tag),
              ),
          ],
        ),
        ]),
        _Section(label: 'Notes', children: [
        TextFormField(
          initialValue: wizard.notes,
          maxLength: 280,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Notes',
            hintText: 'Markings, feeding spot…',
            border: OutlineInputBorder(),
          ),
          onChanged: controller.setNotes,
        ),
        ]),
      ],
      ),
    );
  }

  static String _tagLabel(String tag) => switch (tag) {
        'food-loving' => 'Food-loving',
        'keeps-distance' => 'Keeps distance',
        'avoid' => 'Avoid',
        _ => '${tag[0].toUpperCase()}${tag.substring(1)}',
      };
}

// --- Step 3: confirm (S-07d) ------------------------------------------------

class _ConfirmStep extends ConsumerWidget {
  const _ConfirmStep();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final wizard = ref.watch(registerWizardProvider);
    final submit = ref.watch(registerControllerProvider);
    final progress =
        submit.isLoading ? ref.watch(registerProgressProvider) : null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      children: [
        if (submit.hasError) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: Border.all(color: context.snout.redPencil),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              'Sorry, that didn’t go through. Check your connection and try '
              'again. Everything you entered is still here.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: context.snout.ink),
            ),
          ),
          const SizedBox(height: AppSpace.m),
        ],
        _FramedKey(
            photo: wizard.bodyPhotos[wizard.keyIndex],
            frame: wizard.effectiveKeyFrame,
            maxHeight: 220),
        const SizedBox(height: AppSpace.s),
        EntryLine(parts: [
          'New entry',
          if (wizard.kind != null) kindLabel(wizard.kind!),
        ]),
        const SizedBox(height: 4),
        Text(wizard.name.trim(), style: theme.textTheme.displaySmall),
        const SizedBox(height: AppSpace.m),
        // Key photo first: the order they're saved in.
        _FilingStrip(photos: [
          wizard.bodyPhotos[wizard.keyIndex],
          for (var i = 0; i < wizard.bodyPhotos.length; i++)
            if (i != wizard.keyIndex) wizard.bodyPhotos[i],
        ], progress: progress),
        const SizedBox(height: AppSpace.m),
        Ledger(rows: [
          if (wizard.kind != null)
            ('Kind', Text(kindLabel(wizard.kind!))),
          ('Sex', Text(_cap(wizard.sex))),
          ('Age', Text(_cap(wizard.ageBand))),
          ('Ear notch', Text(_cap(wizard.earNotch))),
          ('Collar', Text(_cap(wizard.collar))),
          if (wizard.breedLabel != null)
            ('Breed', Text(breedDisplayName(wizard.breedLabel))),
          if (wizard.temperamentTags.isNotEmpty)
            ('Temperament', Text(wizard.temperamentTags.join(', '))),
          if (wizard.homeCell != null)
            ('Lives in', Text(placeText(wizard.areaLabel, wizard.city))),
          if (wizard.kind != null)
            ('On the map', Text(wizard.onMap ? 'Shown' : 'Hidden')),
          if (wizard.notes.trim().isNotEmpty)
            ('Notes', Text(wizard.notes.trim())),
        ]),
        const SizedBox(height: AppSpace.m),
        Text(
          'Anyone using Snoutbook can see this profile.',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: context.snout.inkMuted, height: 1.4),
        ),
      ],
    );
  }

  static String _cap(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
}

/// The details step's "Show on the map" switch. On by default for a street
/// dog; a pet stays off unless its owner turns it on through the warning
/// sheet (ADR-0023 § 5). Nothing is placed until Register.
class _MapSwitch extends ConsumerWidget {
  const _MapSwitch({required this.kind, required this.value});

  final DogKind kind;
  final bool value;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(registerWizardProvider.notifier);
    return MapShowToggle(
      kind: kind,
      value: value,
      switchKey: const Key('register-map-switch'),
      onChanged: (on) async {
        if (on && kind == DogKind.pet && !await confirmPetOnMap(context)) {
          return;
        }
        controller.setShowOnMap(on);
      },
    );
  }
}

// --- Upload progress on the confirm step ----------------------------------

enum _Filing { idle, waiting, saving, saved }

/// The confirm step's photos. While registering, each one shows where it is:
/// waiting (faded), being saved (an ink line runs under it), or saved (full
/// colour, a solid line, a tick). Driven by the server's confirmation of each
/// photo ([registerProgressProvider]), never by a timer.
class _FilingStrip extends ConsumerWidget {
  const _FilingStrip({required this.photos, required this.progress});

  final List<Uint8List> photos;
  final RegisterProgress? progress;

  /// A photo sent early (ADR-0045) shows its own upload; the rest, the
  /// register's count.
  _Filing _stateOf(int i, PhotoUploadQueue uploads) {
    final p = progress;
    if (p == null) return _Filing.idle;
    switch (uploads.statusOf(photos[i])) {
      case PhotoUploadStatus.done:
        return _Filing.saved;
      case PhotoUploadStatus.uploading || PhotoUploadStatus.retrying:
        return _Filing.saving;
      case PhotoUploadStatus.failed || null:
        break;
    }
    if (i < p.saved) return _Filing.saved;
    if (i == p.saved) return _Filing.saving;
    return _Filing.waiting;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(photoUploadChangesProvider);
    final uploads = ref.read(photoUploadQueueProvider);
    final p = progress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 102,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (var i = 0; i < photos.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _FilingPhoto(
                      bytes: photos[i],
                      number: i + 1,
                      state: _stateOf(i, uploads)),
                ),
            ],
          ),
        ),
        if (p != null && p.total > 0) ...[
          const SizedBox(height: AppSpace.s),
          Text(
            'PHOTOS SAVED  ${p.saved} / ${p.total}',
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: context.snout.inkMuted),
          ),
        ],
      ],
    );
  }
}

class _FilingPhoto extends StatefulWidget {
  const _FilingPhoto(
      {required this.bytes, required this.number, required this.state});

  final Uint8List bytes;
  final int number;
  final _Filing state;

  @override
  State<_FilingPhoto> createState() => _FilingPhotoState();
}

class _FilingPhotoState extends State<_FilingPhoto>
    with SingleTickerProviderStateMixin {
  late final AnimationController _run = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400));

  void _sync(bool reduceMotion) {
    if (widget.state == _Filing.saving && !reduceMotion) {
      if (!_run.isAnimating) _run.repeat();
    } else {
      _run.stop();
    }
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final reduce = MediaQuery.disableAnimationsOf(context);
    _sync(reduce);
    final state = widget.state;
    final label = switch (state) {
      _Filing.idle => 'Photo ${widget.number}',
      _Filing.waiting => 'Photo ${widget.number}, waiting',
      _Filing.saving => 'Photo ${widget.number}, saving',
      _Filing.saved => 'Photo ${widget.number}, saved',
    };
    return Semantics(
      label: label,
      image: true,
      excludeSemantics: true,
      child: SizedBox(
        width: 96,
        child: Column(
          children: [
            Stack(
              children: [
                AnimatedOpacity(
                  opacity: state == _Filing.waiting ? 0.35 : 1,
                  duration: reduce
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: Image.memory(widget.bytes,
                        width: 96, height: 96, fit: BoxFit.cover),
                  ),
                ),
                if (state == _Filing.saved)
                  Positioned(
                    right: 4,
                    bottom: 4,
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: t.paper,
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: Icon(PhosphorIcons.check(), size: 14, color: t.greenInk),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              key: ValueKey(reduce ? 'filing-line-still' : 'filing-line-running'),
              height: 2,
              width: 96,
              child: AnimatedBuilder(
                animation: _run,
                builder: (context, _) => CustomPaint(
                  painter: _FilingLinePainter(
                    state: state,
                    // Reduce Motion: a still half line instead of a running one.
                    phase: reduce ? null : _run.value,
                    ink: t.ink,
                    rule: t.rule,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The line under a photo: empty while idle or waiting, a stretch of ink that
/// runs left to right while saving, solid ink once saved.
class _FilingLinePainter extends CustomPainter {
  _FilingLinePainter(
      {required this.state, required this.phase, required this.ink, required this.rule});

  final _Filing state;
  final double? phase;
  final Color ink;
  final Color rule;

  @override
  void paint(Canvas canvas, Size size) {
    if (state == _Filing.idle) return;
    final full = Offset.zero & size;
    canvas.drawRect(full, Paint()..color = rule);
    switch (state) {
      case _Filing.saved:
        canvas.drawRect(full, Paint()..color = ink);
      case _Filing.saving:
        final p = phase;
        final seg = size.width * 0.4;
        final left = p == null ? 0.0 : (size.width + seg) * p - seg;
        canvas.drawRect(
          Rect.fromLTWH(left, 0, p == null ? size.width / 2 : seg, size.height)
              .intersect(full),
          Paint()..color = ink,
        );
      case _Filing.idle:
      case _Filing.waiting:
        break;
    }
  }

  @override
  bool shouldRepaint(_FilingLinePainter old) =>
      old.state != state ||
      old.phase != phase ||
      old.ink != ink ||
      old.rule != rule;
}
