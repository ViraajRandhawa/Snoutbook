import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/images/image_pipeline.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/breed_field.dart';
import '../../../core/widgets/choice_field.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/breeds/breed_labels.dart';
import '../../../data/dogs/dog.dart';
import '../application/register_controller.dart';
import '../application/register_wizard_controller.dart';

/// REGISTER WIZARD (S-07a–d, F-003): photos → nose → details → confirm.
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
      WizardStep.nose => 'Nose print',
      WizardStep.details => 'Details',
      WizardStep.confirm => 'Confirm',
    };

    return Scaffold(
      appBar: AppBar(
        title: Text('Introducing · $stepTitle'),
        leading: BackButton(
          onPressed: () {
            if (wizard.step == WizardStep.photos) {
              context.pop(); // abandon = discard (autoDispose clears the draft)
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
                backgroundColor: AppColors.honeySoft,
              ),
            ),
            Expanded(
              child: switch (wizard.step) {
                WizardStep.photos => const _PhotosStep(),
                WizardStep.nose => const _NoseStep(),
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

class _SubmitButton extends ConsumerWidget {
  const _SubmitButton({required this.submitting});

  final bool submitting;

  Future<void> _submit(BuildContext context, WidgetRef ref) async {
    final draft = ref.read(registerWizardProvider).toDraft();
    try {
      final id =
          await ref.read(registerControllerProvider.notifier).submit(draft);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${draft.details.name} registered 🐾')),
      );
      context.pushReplacement('/dog/$id');
    } catch (_) {
      // The error banner on the confirm step explains; the draft is intact and
      // this button is the retry (AC6).
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FilledButton.icon(
      onPressed: submitting ? null : () => _submit(context, ref),
      icon: submitting
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.check),
      label: Text(submitting ? 'Introducing…' : 'Introduce them'),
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final wizard = ref.watch(registerWizardProvider);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      children: [
        Text('Who are we meeting?', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(
          'Clear photos are how neighbours — and later the scanner — will '
          'recognise them. 2–5 shots work best: whole body, face, anything '
          'distinctive.',
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: AppColors.mocha, height: 1.4),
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
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Camera'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _add(ref, ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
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
      final scheme = Theme.of(context).colorScheme;
      return AspectRatio(
        aspectRatio: 4 / 3,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.pets, size: 44, color: scheme.outline),
                const SizedBox(height: 8),
                Text('Add the first photo',
                    style: TextStyle(color: scheme.onSurfaceVariant)),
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
                borderRadius: BorderRadius.circular(12),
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
      color: Colors.black54,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.all(4),
          child: Icon(Icons.close, size: 16, color: Colors.white),
        ),
      ),
    );
  }
}

// --- Step 2: nose print (S-07b, composes F-005) ----------------------------

class _NoseStep extends ConsumerWidget {
  const _NoseStep();

  Future<void> _add(WidgetRef ref, ImageSource source) async {
    final bytes = await ref.read(imageCaptureProvider)(source);
    if (bytes != null) {
      ref.read(registerWizardProvider.notifier).addNosePhoto(bytes);
    }
  }

  Future<void> _skip(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Skip the nose print?'),
        // Honest copy (F-005 T4): helps future identification — no overclaim
        // about what today's app does with it.
        content: const Text(
          'A nose print is as unique as a fingerprint. Capturing it now helps '
          'us recognise them later — but if they aren’t up for a close-up '
          'today, you can add it from their profile whenever.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep trying'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Skip for now'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      ref.read(registerWizardProvider.notifier)
        ..skipNose()
        ..next();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final wizard = ref.watch(registerWizardProvider);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      children: [
        Text('The nose knows', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(
          'Up to 3 close-ups of their nose, filling the frame. Zoom in on '
          'each shot — if you can see the little ridges, it’s a keeper.',
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: AppColors.mocha, height: 1.4),
        ),
        const SizedBox(height: AppSpace.m),
        // Capture tips (F005-T1): always visible here — this screen IS the
        // first-use surface, and it stays reachable on every visit.
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.sageSoft,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Tips for a good nose shot',
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Text(
                '☀️ Daylight beats flash\n'
                '🤳 About 10 cm away, hold steady\n'
                '🧘 Wait for a calm moment — let them sniff your hand first\n'
                '🔍 Check the shot: ridges visible?',
                style: theme.textTheme.bodySmall?.copyWith(height: 1.6),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.m),
        if (wizard.nosePhotos.isNotEmpty) ...[
          _NoseShotRow(
            photos: wizard.nosePhotos,
            onRemove: (i) =>
                ref.read(registerWizardProvider.notifier).removeNosePhoto(i),
          ),
          const SizedBox(height: AppSpace.m),
        ],
        if (wizard.nosePhotos.length < WizardState.maxNosePhotos)
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _add(ref, ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Camera'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _add(ref, ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Gallery'),
                ),
              ),
            ],
          ),
        const SizedBox(height: AppSpace.s),
        if (wizard.nosePhotos.isEmpty)
          TextButton(
            onPressed: () => _skip(context, ref),
            child: const Text('They aren’t up for it — skip'),
          ),
      ],
    );
  }
}

class _NoseShotRow extends StatelessWidget {
  const _NoseShotRow({required this.photos, required this.onRemove});

  final List<Uint8List> photos;
  final void Function(int) onRemove;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < photos.length; i++) ...[
          Expanded(
            child: Stack(
              children: [
                GestureDetector(
                  // Zoomed review (F005-T2): ridges visible or retake.
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (context) => Dialog(
                      child: InteractiveViewer(
                        maxScale: 8,
                        child: Image.memory(photos[i]),
                      ),
                    ),
                  ),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(photos[i], fit: BoxFit.cover),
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
          if (i < photos.length - 1) const SizedBox(width: 8),
        ],
      ],
    );
  }
}

// --- Step 3: details (S-07c) ------------------------------------------------

class _DetailsStep extends ConsumerWidget {
  const _DetailsStep();

  void _explainEarNotch(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('What’s an ear notch?'),
        content: const Text(
          'A small, healed notch cut into one ear — the standard marker that a '
          'street dog has been sterilised and vaccinated under an Animal Birth '
          'Control (ABC) programme. It’s the single most useful thing to record '
          'about a community dog’s care.',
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
            hintText: 'What do people call them?',
            border: OutlineInputBorder(),
            counterText: '',
          ),
          onChanged: controller.setName,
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
            icon: const Icon(Icons.info_outline, size: 18),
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
        Text('Temperament', style: theme.textTheme.labelLarge),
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
            hintText: 'Distinguishing marks, feeding spot, story…',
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
        'avoid' => 'Avoid ⚠️',
        _ => '${tag[0].toUpperCase()}${tag.substring(1)}',
      };
}

// --- Step 4: confirm (S-07d) ------------------------------------------------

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
              color: theme.colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            child: Text(
              'Couldn’t register just now — check your connection and try '
              'again. Everything you entered is still here.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onErrorContainer),
            ),
          ),
          const SizedBox(height: AppSpace.m),
        ],
        Text('Meet ${wizard.name.trim()}', style: theme.textTheme.headlineSmall),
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
                    borderRadius: BorderRadius.circular(12),
                    child:
                        Image.memory(photo, width: 96, height: 96, fit: BoxFit.cover),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.m),
        _SummaryRow('Sex', _cap(wizard.sex)),
        _SummaryRow('Age', _cap(wizard.ageBand)),
        _SummaryRow('Ear notch', _cap(wizard.earNotch)),
        _SummaryRow('Collar', _cap(wizard.collar)),
        if (wizard.breedLabel != null)
          _SummaryRow('Breed', breedDisplayName(wizard.breedLabel)),
        _SummaryRow(
          'Nose print',
          wizard.nosePhotos.isEmpty
              ? 'Skipped — add later from the profile'
              : '${wizard.nosePhotos.length} shot${wizard.nosePhotos.length == 1 ? '' : 's'} captured',
        ),
        if (wizard.temperamentTags.isNotEmpty)
          _SummaryRow('Temperament', wizard.temperamentTags.join(', ')),
        if (wizard.areaLabel.trim().isNotEmpty)
          _SummaryRow('Area', wizard.areaLabel.trim()),
        if (wizard.notes.trim().isNotEmpty) ...[
          const SizedBox(height: AppSpace.s),
          Text('Notes', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(wizard.notes.trim(), style: theme.textTheme.bodyMedium),
        ],
        const SizedBox(height: AppSpace.m),
        Text(
          'This creates a public profile any Snoutbook user can see — that’s the '
          'point: whoever meets ${wizard.name.trim()} next will know who '
          'they are.',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: AppColors.mocha, height: 1.4),
        ),
      ],
    );
  }

  static String _cap(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: AppColors.mocha)),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
