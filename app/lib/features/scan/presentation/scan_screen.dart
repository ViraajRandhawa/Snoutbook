import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/images/image_capture.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../data/scan/scan_result.dart';
import '../application/scan_controller.dart';

/// SCAN (S-05/S-06). Capture a dog, run recognition, show the result — the
/// product's reason to exist. In the beta the recognition is a labelled MOCK
/// (real embeddings land in M2); the flow, states, and UI are the real thing.
class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key});

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> {
  Uint8List? _photo;

  Future<void> _capture(ImageSource source) async {
    final bytes = await captureImage(source);
    if (bytes == null || !mounted) return;
    setState(() => _photo = bytes);
    await ref.read(scanControllerProvider.notifier).analyze();
  }

  void _reset() {
    ref.read(scanControllerProvider.notifier).reset();
    setState(() => _photo = null);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(scanControllerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Scan a dog')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            children: [
              const _MockBanner(),
              const SizedBox(height: 16),
              Expanded(
                child: _photo == null
                    ? _CapturePrompt(onCapture: _capture)
                    : _ScanBody(photo: _photo!, state: state, onReset: _reset),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MockBanner extends StatelessWidget {
  const _MockBanner();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.science_outlined, size: 20, color: scheme.onTertiaryContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Demo recognition — matches are simulated, not real AI yet.',
              style: TextStyle(color: scheme.onTertiaryContainer, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _CapturePrompt extends StatelessWidget {
  const _CapturePrompt({required this.onCapture});

  final void Function(ImageSource) onCapture;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.center_focus_strong, size: 72, color: scheme.primary),
        const SizedBox(height: 16),
        Text('Met a dog?', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(
          'Take a clear photo and we’ll tell you who they are.',
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 28),
        FilledButton.icon(
          onPressed: () => onCapture(ImageSource.camera),
          icon: const Icon(Icons.photo_camera),
          label: const Text('Open camera'),
          style: FilledButton.styleFrom(minimumSize: const Size(220, 52)),
        ),
        const SizedBox(height: 12),
        TextButton.icon(
          onPressed: () => onCapture(ImageSource.gallery),
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Choose from gallery'),
        ),
      ],
    );
  }
}

class _ScanBody extends StatelessWidget {
  const _ScanBody({
    required this.photo,
    required this.state,
    required this.onReset,
  });

  final Uint8List photo;
  final AsyncValue<ScanResult?> state;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: Image.memory(photo, fit: BoxFit.cover),
          ),
        ),
        const SizedBox(height: 20),
        Expanded(
          child: state.when(
            loading: () => const _Analyzing(),
            error: (_, _) => _ResultMessage(
              icon: Icons.error_outline,
              title: 'Something went wrong',
              subtitle: 'Please try scanning again.',
              onReset: onReset,
            ),
            data: (result) => result == null
                ? const _Analyzing()
                : _ScanResultView(result: result, onReset: onReset),
          ),
        ),
      ],
    );
  }
}

class _Analyzing extends StatelessWidget {
  const _Analyzing();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text('Analyzing…', style: Theme.of(context).textTheme.titleMedium),
      ],
    );
  }
}

class _ScanResultView extends StatelessWidget {
  const _ScanResultView({required this.result, required this.onReset});

  final ScanResult result;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (result.outcome == ScanOutcome.noMatch || result.matchedDog == null) {
      return _ResultMessage(
        icon: Icons.help_outline,
        title: 'No match found',
        subtitle: "We don't recognise this dog yet. Want to register them?",
        onReset: onReset,
        extraAction: FilledButton.tonalIcon(
          onPressed: () => context.pushReplacement('/register'),
          icon: const Icon(Icons.add_a_photo_outlined),
          label: const Text('Register this dog'),
        ),
      );
    }

    final dog = result.matchedDog!;
    final pct = ((result.score ?? 0) * 100).round();
    final confident = result.outcome == ScanOutcome.match;

    return ListView(
      children: [
        Row(
          children: [
            Icon(
              confident ? Icons.check_circle : Icons.info_outline,
              color: confident ? Colors.green : theme.colorScheme.tertiary,
            ),
            const SizedBox(width: 8),
            Text(
              confident ? 'Match found' : 'Possible match',
              style: theme.textTheme.titleMedium,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          confident
              ? "We think this is a dog you can meet again."
              : "This might be someone we know — take a closer look.",
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        Card(
          clipBehavior: Clip.antiAlias,
          elevation: 0,
          color: theme.colorScheme.surfaceContainerHighest,
          child: InkWell(
            onTap: () => context.push('/dog/${dog.id}'),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  DogPhoto(dog: dog, size: 72, borderRadius: 14),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(dog.name, style: theme.textTheme.titleLarge),
                        const SizedBox(height: 2),
                        Text('$pct% match (simulated)',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            )),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: onReset,
          icon: const Icon(Icons.refresh),
          label: const Text('Scan another'),
        ),
      ],
    );
  }
}

class _ResultMessage extends StatelessWidget {
  const _ResultMessage({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onReset,
    this.extraAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onReset;
  final Widget? extraAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 48, color: theme.colorScheme.outline),
        const SizedBox(height: 12),
        Text(title, style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        if (extraAction != null) ...[extraAction!, const SizedBox(height: 12)],
        OutlinedButton.icon(
          onPressed: onReset,
          icon: const Icon(Icons.refresh),
          label: const Text('Try again'),
        ),
      ],
    );
  }
}
