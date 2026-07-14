import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/images/image_capture.dart';
import '../../../data/dogs/dog_repository.dart';
import '../application/register_controller.dart';

/// REGISTER (S-07). A single-screen form for the beta: photo + the identity
/// fields the community needs. Temperament tags, nose print, and the wizard
/// steps arrive with later milestones.
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _area = TextEditingController();
  final _notes = TextEditingController();

  Uint8List? _photo;
  String _sex = 'unknown';
  String _ageBand = 'adult';
  String _earNotch = 'unsure';

  @override
  void dispose() {
    _name.dispose();
    _area.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    final bytes = await captureImage(source);
    if (bytes != null && mounted) setState(() => _photo = bytes);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final draft = DogDraft(
      name: _name.text.trim(),
      sex: _sex,
      ageBand: _ageBand,
      earNotch: _earNotch,
      areaLabel: _area.text.trim(),
      notes: _notes.text.trim(),
      photoBase64: _photo == null ? null : base64Encode(_photo!),
    );

    try {
      final id =
          await ref.read(registerControllerProvider.notifier).submit(draft);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${draft.name} registered 🐾')),
      );
      context.pushReplacement('/dog/$id');
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not register. Check your connection.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final submitting = ref.watch(registerControllerProvider).isLoading;

    return Scaffold(
      appBar: AppBar(title: const Text('Register a dog')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              _PhotoField(photo: _photo, onPick: _pickPhoto),
              const SizedBox(height: 24),
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Name *',
                  hintText: 'What do people call them?',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'A name is required' : null,
              ),
              const SizedBox(height: 16),
              _ChoiceField(
                label: 'Sex',
                value: _sex,
                options: const {
                  'male': 'Male',
                  'female': 'Female',
                  'unknown': 'Unknown',
                },
                onChanged: (v) => setState(() => _sex = v),
              ),
              const SizedBox(height: 16),
              _ChoiceField(
                label: 'Age',
                value: _ageBand,
                options: const {
                  'puppy': 'Puppy',
                  'adult': 'Adult',
                  'senior': 'Senior',
                  'unknown': 'Unknown',
                },
                onChanged: (v) => setState(() => _ageBand = v),
              ),
              const SizedBox(height: 16),
              _ChoiceField(
                label: 'Ear notch (sterilised marker)',
                value: _earNotch,
                options: const {
                  'yes': 'Yes',
                  'no': 'No',
                  'unsure': 'Unsure',
                },
                onChanged: (v) => setState(() => _earNotch = v),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _area,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Area / locality',
                  hintText: 'e.g. Koramangala 5th block',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _notes,
                maxLength: 280,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Notes',
                  hintText: 'Temperament, distinguishing marks, feeding spot…',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: submitting ? null : _submit,
                icon: submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text(submitting ? 'Registering…' : 'Register dog'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoField extends StatelessWidget {
  const _PhotoField({required this.photo, required this.onPick});

  final Uint8List? photo;
  final void Function(ImageSource) onPick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 4 / 3,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(20),
            ),
            child: photo == null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.pets, size: 44, color: scheme.outline),
                        const SizedBox(height: 8),
                        Text('Add a photo',
                            style: TextStyle(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  )
                : ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.memory(photo!, fit: BoxFit.cover),
                  ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => onPick(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Camera'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => onPick(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Gallery'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// A labelled segmented picker for the small controlled-vocab fields.
class _ChoiceField extends StatelessWidget {
  const _ChoiceField({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final entry in options.entries)
              ChoiceChip(
                label: Text(entry.value),
                selected: value == entry.key,
                onSelected: (_) => onChanged(entry.key),
              ),
          ],
        ),
      ],
    );
  }
}
