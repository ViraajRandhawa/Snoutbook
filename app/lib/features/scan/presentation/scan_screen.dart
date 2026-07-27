import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/images/image_pipeline.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../data/scan/scan_result.dart';
import '../application/scan_controller.dart';
import 'nose_camera_view.dart';

/// SCAN (S-05/S-06). Aim at a dog's nose, hold steady, and the frame freezes
/// itself and scans — the product's reason to exist.
///
/// Two honesty notes that outrank any UI polish here:
///  1. The freeze is triggered by **stillness**, not nose detection — nothing
///     on-device can recognise a nose yet (F-008, M2 · TD-BETA-NOSE).
///  2. Recognition is **real** (F-011: the photo is sent to the deployed AI
///     service and matched against registered dogs' embeddings) but its
///     accuracy is **not yet validated** — confidence thresholds are
///     uncalibrated placeholders until the `field-v1` bake-off runs (TD-003).
///     Every result on this screen says so; nose prints are captured but
///     never matched in V1 (ADR-0009).
class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key});

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> {
  Uint8List? _photo;

  Future<void> _onCaptured(Uint8List bytes) async {
    if (!mounted) return;
    setState(() => _photo = bytes);
    await ref.read(scanControllerProvider.notifier).analyze(bytes);
  }

  Future<void> _pickFromGallery() async {
    // captureAndPrepare, not the raw picker: every capture flow must produce
    // byte-identical processing (1280px/q80/EXIF-stripped) so a scan's
    // embedding is comparable to how the dog was registered (BUG-005
    // follow-up — see nose_camera_view.dart's _capture for the same fix).
    final bytes = await captureAndPrepare(ImageSource.gallery);
    if (bytes == null) return;
    await _onCaptured(bytes);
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
          padding: const EdgeInsets.fromLTRB(
              AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.l),
          child: Column(
            children: [
              const _MockBanner(),
              const SizedBox(height: 14),
              Expanded(
                child: _photo == null
                    ? NoseCameraView(
                        onCaptured: _onCaptured,
                        onPickGallery: _pickFromGallery,
                      )
                    : _ScanBody(photo: _photo!, state: state, onReset: _reset),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// TD-003: thresholds are uncalibrated placeholders until the `field-v1`
/// bake-off runs. This banner is not decoration — it's the thing standing
/// between "real model, unproven accuracy" and a lie about identifying a dog.
class _MockBanner extends StatelessWidget {
  const _MockBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.blushSoft,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        children: [
          const Text('🧪', style: TextStyle(fontSize: 16)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Real AI, unvalidated — matches use the real model, but '
              'accuracy hasn’t been field-tested yet.',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: AppColors.cocoa),
            ),
          ),
        ],
      ),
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
          borderRadius: BorderRadius.circular(AppRadius.card),
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: Image.memory(photo, fit: BoxFit.cover),
          ),
        ),
        const SizedBox(height: AppSpace.l),
        Expanded(
          child: state.when(
            loading: () => const _Analyzing(),
            error: (_, _) => _ResultMessage(
              emoji: '😵',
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
        const Text('🐕', style: TextStyle(fontSize: 44)),
        const SizedBox(height: 14),
        const CircularProgressIndicator(),
        const SizedBox(height: 14),
        Text('Having a look…', style: Theme.of(context).textTheme.titleMedium),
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

    if (result.outcome == ScanOutcome.rejected) {
      final (emoji, title, subtitle) = switch (result.rejectionReason) {
        RejectionReason.noDog => (
          '🔍',
          'No dog found',
          "We couldn't spot a dog in that photo — try getting a bit closer.",
        ),
        RejectionReason.tooBlurry => (
          '📸',
          'A little blurry',
          'Hold the camera steady and try again.',
        ),
        RejectionReason.tooSmall => (
          '🔍',
          'Too far away',
          'Get a bit closer so the dog fills more of the frame.',
        ),
        _ => (
          '🤔',
          "Couldn't read that photo",
          'Please try scanning again.',
        ),
      };
      return _ResultMessage(
        emoji: emoji,
        title: title,
        subtitle: subtitle,
        onReset: onReset,
      );
    }

    if (result.outcome == ScanOutcome.noMatch || result.matchedDog == null) {
      return _ResultMessage(
        emoji: '🤔',
        title: 'No match found',
        subtitle: "We don't know this one yet. Want to introduce them?",
        onReset: onReset,
        extraAction: FilledButton.icon(
          onPressed: () => context.pushReplacement('/register'),
          icon: const Icon(Icons.favorite_rounded),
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
            Text(confident ? '🎉' : '🤔', style: const TextStyle(fontSize: 20)),
            const SizedBox(width: 8),
            Text(
              confident ? 'Match found' : 'Possible match',
              style: theme.textTheme.titleMedium?.copyWith(
                color: confident ? AppColors.clover : AppColors.cocoa,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          confident
              ? 'We think this is a dog you can meet again.'
              : 'This might be someone we know — take a closer look.',
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.mocha),
        ),
        const SizedBox(height: AppSpace.m),
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            boxShadow: kCozyShadow,
          ),
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => context.push('/dog/${dog.id}'),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    DogPhoto(dog: dog, size: 72, borderRadius: 20),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(dog.name, style: theme.textTheme.titleLarge),
                          const SizedBox(height: 2),
                          Text(
                            '$pct% match',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: AppColors.mocha),
                          ),
                          // Shown only when the service positively confirmed
                          // it — a null `nearby` means nobody knew, and silence
                          // is the honest rendering of that (ADR-0008).
                          if (result.nearby == true) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                const Icon(Icons.place_rounded,
                                    size: 14, color: AppColors.clover),
                                const SizedBox(width: 4),
                                Text(
                                  'Usually seen around here',
                                  style: theme.textTheme.bodySmall
                                      ?.copyWith(color: AppColors.clover),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded,
                        color: AppColors.mocha),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpace.l),
        OutlinedButton.icon(
          onPressed: onReset,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Scan another'),
        ),
      ],
    );
  }
}

class _ResultMessage extends StatelessWidget {
  const _ResultMessage({
    required this.emoji,
    required this.title,
    required this.subtitle,
    required this.onReset,
    this.extraAction,
  });

  final String emoji;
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
        Text(emoji, style: const TextStyle(fontSize: 44)),
        const SizedBox(height: 12),
        Text(title, style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.mocha),
        ),
        const SizedBox(height: AppSpace.l),
        if (extraAction != null) ...[extraAction!, const SizedBox(height: 10)],
        OutlinedButton.icon(
          onPressed: onReset,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try again'),
        ),
      ],
    );
  }
}
