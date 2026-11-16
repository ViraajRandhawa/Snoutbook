import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/images/dog_vision.dart';
import '../../../core/images/image_pipeline.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/breed_field.dart';
import '../../../core/widgets/notebook/notebook_objects.dart';
import '../../../core/widgets/choice_field.dart';
import '../../../core/widgets/key_photo_framer.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/breeds/breed_labels.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/map/map_pin.dart';
import '../../map/data/map_location.dart';
import '../../map/presentation/map_share.dart';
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

    final stepIndex = WizardStep.values.indexOf(wizard.step);
    final stepTitle = switch (wizard.step) {
      WizardStep.photos => 'Photos',
      WizardStep.details => 'Details',
      WizardStep.confirm => 'Confirm',
    };

    return Scaffold(
      appBar: AppBar(
        title: Text('Register · $stepTitle'),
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
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: LinearProgressIndicator(
                value: (stepIndex + 1) / WizardStep.values.length,
                borderRadius: BorderRadius.circular(4),
                backgroundColor: context.snout.grid,
              ),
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

class _SubmitButton extends ConsumerStatefulWidget {
  const _SubmitButton({required this.submitting});

  final bool submitting;

  @override
  ConsumerState<_SubmitButton> createState() => _SubmitButtonState();
}

class _SubmitButtonState extends ConsumerState<_SubmitButton> {
  bool _locating = false;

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
    // One fix serves both the map pin and the ~5 km matching area. A failed
    // fix never blocks registering: the dog is saved without a pin and the
    // snackbar says why (ADR-0023 § 3, trade-offs).
    PinFix? fix;
    if (wizard.onMap) {
      setState(() => _locating = true);
      fix = await ref.read(mapLocationProvider).pinCell(wizard.kind!);
      if (!mounted) return false;
      setState(() => _locating = false);
    }
    final draft = wizard.toDraft(pinCell: fix?.cell);
    final problem = fix?.problem;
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
              : problem == null
                  ? '$name is registered. Thank you!'
                  : '$name is registered, but not on the map yet. '
                      '${pinProblemText(problem)} You can add them from '
                      'their profile.'),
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
    final busy = widget.submitting || _locating || _tapped;
    return FilledButton.icon(
      onPressed: busy ? null : _submit,
      icon: Icon(PhosphorIcons.check()),
      label: Text(_locating
          ? 'Finding where you are…'
          : widget.submitting
              ? 'Registering…'
              : 'Register'),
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

  Future<void> _frameKey(BuildContext context, WidgetRef ref) async {
    final wizard = ref.read(registerWizardProvider);
    final current = wizard.effectiveKeyFrame;
    if (current == null) return;
    final fallback = wizard.copyWith(resetKeyFrame: true).effectiveKeyFrame!;
    final frame = await showKeyPhotoFramer(context,
        bytes: wizard.bodyPhotos[wizard.keyIndex],
        initial: current,
        fallback: fallback);
    if (frame != null && context.mounted) {
      ref.read(registerWizardProvider.notifier).setKeyFrame(frame);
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
    final wizard = ref.watch(registerWizardProvider);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      children: [
        Text(
          'Add 2–5 clear photos of them: whole body, face and any markings.',
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: context.snout.inkMuted, height: 1.4),
        ),
        const SizedBox(height: AppSpace.l),
        _PhotoGrid(
          wizard: wizard,
          onRemove: (i) =>
              ref.read(registerWizardProvider.notifier).removeBodyPhoto(i),
          onTap: (i) => i == wizard.keyIndex
              ? _frameKey(context, ref)
              : ref.read(registerWizardProvider.notifier).setKeyPhoto(i),
        ),
        if (wizard.bodyPhotos.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s),
          _KeyPhotoNote(wizard: wizard, onFrame: () => _frameKey(context, ref)),
        ],
        const SizedBox(height: AppSpace.m),
        if (wizard.bodyPhotos.length < WizardState.maxBodyPhotos)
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

/// Says which photo is the key photo and how to change it, and flags any
/// photo the phone thinks shows no dog (ADR-0025). Flagged photos can stay:
/// the phone can be wrong, and the server judges again.
class _KeyPhotoNote extends StatelessWidget {
  const _KeyPhotoNote({required this.wizard, required this.onFrame});

  final WizardState wizard;
  final VoidCallback onFrame;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final flagged = [
      for (var i = 0; i < wizard.bodyPhotos.length; i++)
        if (wizard.checkOf(i)?.isRejection ?? false) i + 1,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                wizard.bodyPhotos.length > 1
                    ? 'The key photo is the one people see first. Tap another '
                        'photo to use it instead.'
                    : 'This is the photo people see first.',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: t.inkMuted, height: 1.4),
              ),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: onFrame,
              icon: Icon(PhosphorIcons.crosshair()),
              label: const Text('Frame it'),
            ),
          ],
        ),
        if (flagged.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s),
          Text(
            flagged.length == 1
                ? 'Photo ${flagged.single} may not show the dog clearly. You '
                    'can keep it or swap it for another.'
                : 'Photos ${flagged.join(', ')} may not show the dog clearly. '
                    'You can keep them or swap them for others.',
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: t.redPencil, height: 1.4),
          ),
        ],
      ],
    );
  }
}

String? _verdictLabel(DogCheck? check) => switch (check?.verdict) {
      DogVerdict.noDog => 'NO DOG?',
      DogVerdict.tooSmall => 'TOO SMALL',
      DogVerdict.tooBlurry => 'BLURRY',
      _ => null,
    };

class _PhotoGrid extends StatelessWidget {
  const _PhotoGrid(
      {required this.wizard, required this.onRemove, required this.onTap});

  final WizardState wizard;
  final void Function(int) onRemove;
  final void Function(int) onTap;

  @override
  Widget build(BuildContext context) {
    final photos = wizard.bodyPhotos;
    final t = context.snout;
    final label = Theme.of(context).textTheme.labelSmall;
    if (photos.isEmpty) {
      final theme = Theme.of(context);
      return AspectRatio(
        aspectRatio: 4 / 3,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: context.snout.raised,
            border: Border.all(color: context.snout.rule),
            borderRadius: BorderRadius.circular(2),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(PhosphorIcons.dog(), size: 44, color: context.snout.inkMuted),
                const SizedBox(height: 8),
                Text('Add a photo',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: context.snout.inkMuted)),
              ],
            ),
          ),
        ),
      );
    }
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: [
        for (var i = 0; i < photos.length; i++)
          Semantics(
            button: true,
            label: [
              'Photo ${i + 1}',
              if (i == wizard.keyIndex) 'key photo',
              if (_verdictLabel(wizard.checkOf(i)) case final v?)
                v.toLowerCase().replaceAll('?', ''),
            ].join(', '),
            hint: i == wizard.keyIndex ? 'Frame it' : 'Make it the key photo',
            child: GestureDetector(
              onTap: () => onTap(i),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: i == wizard.keyIndex
                        ? FramedPhoto(
                            bytes: photos[i],
                            frame: wizard.effectiveKeyFrame)
                        : Image.memory(photos[i], fit: BoxFit.cover),
                  ),
                  if (i == wizard.keyIndex ||
                      _verdictLabel(wizard.checkOf(i)) != null)
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: i == wizard.keyIndex ? t.ink : t.redPencil,
                            width: i == wizard.keyIndex ? 2.5 : 1.5,
                          ),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 4,
                    bottom: 4,
                    child: ExcludeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_verdictLabel(wizard.checkOf(i)) case final v?)
                            _TileTag(text: v, color: t.redPencil, label: label),
                          if (i == wizard.keyIndex)
                            _TileTag(text: 'KEY', color: t.ink, label: label),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 4,
                    right: 4,
                    child: _RemoveBadge(onTap: () => onRemove(i)),
                  ),
                ],
              ),
            ),
          ),
      ],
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
    final theme = Theme.of(context);
    final wizard = ref.watch(registerWizardProvider);
    final controller = ref.read(registerWizardProvider.notifier);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      children: [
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
        const SizedBox(height: AppSpace.m),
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
        const SizedBox(height: AppSpace.m),
        Text('TEMPERAMENT',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: context.snout.inkMuted)),
        const SizedBox(height: 8),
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
        const SizedBox(height: AppSpace.m),
        TextFormField(
          initialValue: wizard.areaLabel,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Area / locality',
            hintText: 'e.g. Koramangala 5th block',
            border: OutlineInputBorder(),
          ),
          onChanged: controller.setAreaLabel,
        ),
        const SizedBox(height: AppSpace.m),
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
      ],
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
        Text(wizard.name.trim(), style: theme.textTheme.displaySmall),
        const SizedBox(height: AppSpace.m),
        _FilingStrip(photos: wizard.bodyPhotos, progress: progress),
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
          if (wizard.areaLabel.trim().isNotEmpty)
            ('Area', Text(wizard.areaLabel.trim())),
          if (wizard.notes.trim().isNotEmpty)
            ('Notes', Text(wizard.notes.trim())),
        ]),
        if (wizard.kind != null) ...[
          const SizedBox(height: AppSpace.s),
          _MapSwitch(kind: wizard.kind!, value: wizard.onMap),
        ],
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

/// The confirm step's "Show on the map" switch. On by default for a street
/// dog; a pet stays off unless its owner turns it on through the warning
/// sheet (ADR-0023 § 5). Nothing is placed until Register.
class _MapSwitch extends ConsumerWidget {
  const _MapSwitch({required this.kind, required this.value});

  final DogKind kind;
  final bool value;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(registerWizardProvider.notifier);
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Show on the map'),
      subtitle: Text(mapShareHint(kind)),
      isThreeLine: true,
      value: value,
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
class _FilingStrip extends StatelessWidget {
  const _FilingStrip({required this.photos, required this.progress});

  final List<Uint8List> photos;
  final RegisterProgress? progress;

  _Filing _stateOf(int i) {
    final p = progress;
    if (p == null) return _Filing.idle;
    if (i < p.saved) return _Filing.saved;
    if (i == p.saved) return _Filing.saving;
    return _Filing.waiting;
  }

  @override
  Widget build(BuildContext context) {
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
                      bytes: photos[i], number: i + 1, state: _stateOf(i)),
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
