import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/images/image_pipeline.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/breed_field.dart';
import '../../../core/widgets/notebook/notebook_objects.dart';
import '../../../core/widgets/choice_field.dart';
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
      messenger.showSnackBar(
        SnackBar(
          content: Text(problem == null
              ? '$name is registered. Thank you!'
              : '$name is registered, but not on the map yet. '
                  '${pinProblemText(problem)} You can add them from their '
                  'profile.'),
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
          photos: wizard.bodyPhotos,
          onRemove: (i) =>
              ref.read(registerWizardProvider.notifier).removeBodyPhoto(i),
        ),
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

class _PhotoGrid extends StatelessWidget {
  const _PhotoGrid({required this.photos, required this.onRemove});

  final List<Uint8List> photos;
  final void Function(int) onRemove;

  @override
  Widget build(BuildContext context) {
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
          Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: Image.memory(photos[i], fit: BoxFit.cover),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: _RemoveBadge(onTap: () => onRemove(i)),
              ),
            ],
          ),
      ],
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
        SizedBox(
          height: 96,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final photo in wizard.bodyPhotos)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child:
                        Image.memory(photo, width: 96, height: 96, fit: BoxFit.cover),
                  ),
                ),
            ],
          ),
        ),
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

