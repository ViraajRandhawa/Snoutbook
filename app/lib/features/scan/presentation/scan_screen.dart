import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/images/image_pipeline.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/breeds/breed_labels.dart';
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
///     accuracy is **not yet validated** on the target population — thresholds
///     are calibrated on measurement, but `field-v1` has not run (TD-003).
///     The standing "unvalidated" banner was removed for release (2026-08-01,
///     owner's call); **the honesty now lives entirely in the result copy** —
///     `weak` reads as a shrug, `mid` asks a question, and only `match`
///     asserts. Those three strings are load-bearing, not decoration: they are
///     what stands between this screen and a false identification
///     ([Principle 5](docs/01-product/product-principles.md), ADR-0019).
///     Nose prints are captured but never matched in V1 (ADR-0009).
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
    // Through the provider, not the top-level function (BUG-024): calling
    // `captureAndPrepare` directly made the gallery scan the one capture flow a
    // widget test could not drive, so the path most likely to regress was the
    // one with no test able to reach it. The provider still resolves to exactly
    // that function in production — every capture flow produces identical
    // processing (1280px/q80/EXIF-stripped) so a scan's embedding is comparable
    // to how the dog was registered.
    final bytes = await ref.read(imageCaptureProvider)(ImageSource.gallery);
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
      appBar: AppBar(title: const Text('Who’s this?')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.l),
          child: Column(
            children: [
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
            error: (error, _) => _ResultMessage(
              emoji: '😵',
              title: 'Something went wrong',
              subtitle: failureSubtitle(error),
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

/// Why the scan failed, in the words the client already chose.
///
/// This screen used to render *every* failure as the same two lines and throw
/// the exception away (`error: (_, _)`). On 2026-08-01 that cost a whole
/// debugging session: a build with an empty AI base URL (BUG-033) threw before
/// any network call, and the screen said exactly what it says for a dropped
/// connection — so the app looked like it had a broken *model*, while the
/// service it was accused of had never received a single request.
///
/// [AiClientException] already carries a precise, human-readable reason
/// ("Not signed in.", "Could not reach the AI service: …"). Surfacing it costs
/// nothing and makes a field report diagnosable; anything else stays generic,
/// because an unrecognised exception has no message worth showing a stranger.
@visibleForTesting
String failureSubtitle(Object error) =>
    error is AiClientException ? error.message : 'Give it another go?';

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
          'No pup in frame',
          'We couldn’t spot anyone in that photo — try getting a bit closer.',
        ),
        RejectionReason.tooBlurry => (
          '📸',
          'A little blurry',
          'Hold the camera steady and try again.',
        ),
        RejectionReason.tooSmall => (
          '🔍',
          'A little far off',
          'Get a bit closer so they fill more of the frame.',
        ),
        _ => (
          '🤔',
          'Couldn’t read that photo',
          'Give it another go?',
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
      // Two different situations, two different messages (BUG-016). Telling
      // someone "nobody has been introduced around here" when the gallery is
      // full and their phone's list is merely stale is a plain falsehood, and
      // it pushes them toward registering a duplicate.
      return result.serviceHadCandidates
          ? _ResultMessage(
              emoji: '🔄',
              title: 'Can’t quite place them',
              subtitle: 'We found some likely friends, but this phone doesn’t '
                  'have their details yet. Check your connection and give it '
                  'another go in a moment.',
              onReset: onReset,
            )
          : _ResultMessage(
              emoji: '🐾',
              title: 'Nobody here yet',
              subtitle: 'No one has been introduced around here. Want them to '
                  'be the first?',
              onReset: onReset,
              extraAction: _registerButton(context),
            );
    }

    final dog = result.matchedDog!;
    final pct = (((result.score ?? 0) * 100).round()).clamp(0, 100);
    final confident = result.outcome == ScanOutcome.match;
    final weak = result.outcome == ScanOutcome.weak;

    // ADR-0019: a scan always ends on a dog, but the copy carries the honesty.
    // `weak` must read as a shrug, never as an identification — the whole
    // anti-false-match protection at this band lives in these words.
    final (emoji, heading, blurb) = switch (result.outcome) {
      ScanOutcome.match => (
        '🎉',
        'We’ve met!',
        'We think this is a friend you can say hello to again.',
      ),
      ScanOutcome.weak => (
        '🤔',
        'Closest we know',
        'This is the nearest friend we have on file — but the likeness is '
            'faint, so treat it as a maybe.',
      ),
      _ => (
        '🤔',
        'Could be…',
        'This might be someone we know — have a closer look and see what '
            'you think.',
      ),
    };

    return ListView(
      children: [
        Row(
          children: [
            Text(emoji, style: const TextStyle(fontSize: 20)),
            const SizedBox(width: 8),
            Text(
              heading,
              style: theme.textTheme.titleMedium?.copyWith(
                color: confident ? AppColors.clover : AppColors.cocoa,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          blurb,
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
                            weak ? '$pct% similar' : '$pct% match',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: AppColors.mocha),
                          ),
                          // A breed line here is what makes the card readable
                          // as a *dog* rather than a score — and it is the
                          // hook into the DOs and DON'Ts one tap away on the
                          // profile. Estimate voice unless the registrant
                          // confirmed it themselves.
                          if (dog.breed case final breed?) ...[
                            const SizedBox(height: 2),
                            Text(
                              breed.confirmed
                                  ? breedDisplayName(breed.label)
                                  : 'Looks mostly '
                                      '${breedDisplayName(breed.label)}',
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(color: AppColors.mocha),
                            ),
                          ],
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
        if (weak) ...[
          const SizedBox(height: AppSpace.m),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.blushSoft,
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            child: Text(
              'We may not know this dog yet. If they’re new around here, give '
              'them a name and they’ll be recognised next time.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.cocoa,
              ),
            ),
          ),
          const SizedBox(height: AppSpace.m),
          _registerButton(context),
        ],
        const SizedBox(height: AppSpace.l),
        OutlinedButton.icon(
          onPressed: onReset,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Meet someone else'),
        ),
      ],
    );
  }
}

/// Shared CTA for both "we might not know this dog" paths (weak match and the
/// empty-gallery case) — same destination, same wording.
Widget _registerButton(BuildContext context) => FilledButton.icon(
  onPressed: () => context.pushReplacement('/register'),
  icon: const Icon(Icons.favorite_rounded),
  label: const Text('Introduce them'),
);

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
