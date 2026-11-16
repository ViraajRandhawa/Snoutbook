import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/images/image_pipeline.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/breeds/breed_labels.dart';
import '../../../data/scan/scan_result.dart';
import '../application/scan_controller.dart';
import 'scan_camera_view.dart';

/// SCAN (S-05/S-06). Fit the dog in the frame, tap the shutter, and the
/// photo is scanned — the product's reason to exist.
///
/// Two honesty notes that outrank any UI polish here:
///  1. Capture is **manual**: nothing on-device detects a dog, so the person
///     decides when to shoot (see `scan_camera_view.dart`).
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
///     Nose prints are no longer collected (ADR-0022).
class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key});

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> {
  Uint8List? _photo;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    // Wake the AI service while the person frames the photo (it sleeps when
    // idle, ADR-0024): on arrival and whenever the app returns to this screen.
    _warmUp();
    _lifecycle = AppLifecycleListener(onResume: _warmUp);
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  void _warmUp() {
    if (!mounted || _photo != null) return;
    try {
      ref.read(aiClientProvider).warmUp();
    } on Object {
      // Best effort: a client that can't be built here fails the real scan
      // with a proper message instead.
    }
  }

  Future<void> _onCaptured(Uint8List bytes) async {
    if (!mounted) return;
    setState(() => _photo = bytes);
    await ref.read(scanControllerProvider.notifier).analyze(bytes);
  }

  /// The phone said "no dog" but the person disagrees: ask the AI service.
  Future<void> _checkAnyway() async {
    final photo = _photo;
    if (photo == null) return;
    await ref
        .read(scanControllerProvider.notifier)
        .analyze(photo, forceServer: true);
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
      appBar: AppBar(title: const Text('Scan')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.l),
          child: Column(
            children: [
              Expanded(
                child: _photo == null
                    ? ScanCameraView(
                        onCaptured: _onCaptured,
                        onPickGallery: _pickFromGallery,
                      )
                    : _ScanBody(
                        photo: _photo!,
                        state: state,
                        onReset: _reset,
                        onCheckAnyway: _checkAnyway,
                      ),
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
    required this.onCheckAnyway,
  });

  final Uint8List photo;
  final AsyncValue<ScanResult?> state;
  final VoidCallback onReset;
  final VoidCallback onCheckAnyway;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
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
              icon: PhosphorIcons.warning(),
              title: 'Sorry, something went wrong',
              subtitle: failureSubtitle(error),
              onReset: onReset,
            ),
            data: (result) => result == null
                ? const _Analyzing()
                : _ScanResultView(
                    result: result,
                    onReset: onReset,
                    onCheckAnyway: onCheckAnyway,
                  ),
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
    error is AiClientException ? error.message : 'Try again.';

/// The wait for a scan. A skeleton in the shape of a result (a badge, a title,
/// two lines) instead of a spinner, so the answer lands in its own place.
class _Analyzing extends StatelessWidget {
  const _Analyzing();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const SkeletonBlock(width: 84, height: 84, radius: 2),
        const SizedBox(height: 18),
        const SkeletonBlock(width: 180, height: 18),
        const SizedBox(height: 10),
        const SkeletonBlock(width: 240, height: 14),
        const SizedBox(height: 22),
        Text('Checking…', style: Theme.of(context).textTheme.bodyLarge),
      ],
    );
  }
}

class _ScanResultView extends StatelessWidget {
  const _ScanResultView({
    required this.result,
    required this.onReset,
    required this.onCheckAnyway,
  });

  final ScanResult result;
  final VoidCallback onReset;
  final VoidCallback onCheckAnyway;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (result.outcome == ScanOutcome.rejected) {
      final (icon, title, subtitle) = switch (result.rejectionReason) {
        RejectionReason.noDog => (
          PhosphorIcons.magnifyingGlass(),
          'We can’t see a dog',
          'We couldn’t find a dog in that photo. Try getting a little closer.',
        ),
        RejectionReason.tooBlurry => (
          PhosphorIcons.camera(),
          'That’s a bit blurry',
          'Hold your phone steady and try again.',
        ),
        RejectionReason.tooSmall => (
          PhosphorIcons.magnifyingGlass(),
          'That’s a bit far away',
          'Get closer so the dog fills more of the frame.',
        ),
        _ => (
          PhosphorIcons.question(),
          'We couldn’t read that photo',
          'Try again.',
        ),
      };
      return _ResultMessage(
        icon: icon,
        title: title,
        subtitle: subtitle,
        onReset: onReset,
        // The phone's own check can miss a dog the AI service would find
        // (ADR-0025); let the person overrule it.
        extraAction: result.checkedOnDevice
            ? TextButton(
                onPressed: onCheckAnyway,
                child: const Text('Check it anyway'),
              )
            : null,
      );
    }

    if (result.outcome == ScanOutcome.noMatch || result.matchedDog == null) {
      // Two different situations, two different messages (BUG-016). Telling
      // someone "nobody has been introduced around here" when the gallery is
      // full and their phone's list is merely stale is a plain falsehood, and
      // it pushes them toward registering a duplicate.
      return result.serviceHadCandidates
          ? _ResultMessage(
              icon: PhosphorIcons.arrowClockwise(),
              title: 'Sorry, we couldn’t load the match',
              subtitle: 'We found dogs that might be them but couldn’t load their '
                  'profiles. Check your connection and try again.',
              onReset: onReset,
            )
          : _ResultMessage(
              icon: PhosphorIcons.dog(),
              title: 'We don’t know this one yet',
              subtitle: 'Register them so others can find them.',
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
    final (icon, heading, blurb) = switch (result.outcome) {
      ScanOutcome.match => (
        PhosphorIcons.checkCircle(),
        'We know this dog',
        'This is very likely ${dog.name}.',
      ),
      ScanOutcome.weak => (
        PhosphorIcons.question(),
        'Not sure about this one',
        '${dog.name} is the closest we have, but they don’t look very alike. '
            'Treat it as a maybe.',
      ),
      _ => (
        PhosphorIcons.question(),
        'Looks like a match',
        'This might be ${dog.name}. Compare the photos to be sure.',
      ),
    };

    return ListView(
      children: [
        Row(
          children: [
            Icon(icon,
                size: 20,
                color: confident ? context.snout.greenInk : context.snout.ink),
            const SizedBox(width: 8),
            Text(
              heading,
              style: theme.textTheme.headlineMedium?.copyWith(
                color: confident ? context.snout.greenInk : context.snout.ink,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          blurb,
          style: theme.textTheme.bodySmall?.copyWith(color: context.snout.inkMuted),
        ),
        const SizedBox(height: AppSpace.m),
        // A flat row, not a card: the screen itself carries the match.
        InkWell(
          onTap: () => context.push('/dog/${dog.id}'),
          child: Padding(
            padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    DogPhoto(dog: dog, size: 72, borderRadius: 2),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(dog.name, style: theme.textTheme.displaySmall),
                          const SizedBox(height: 2),
                          Text(
                            weak ? '$pct% similar' : '$pct% match',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: context.snout.inkMuted),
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
                                  ?.copyWith(color: context.snout.inkMuted),
                            ),
                          ],
                          // Shown only when the service positively confirmed
                          // it — a null `nearby` means nobody knew, and silence
                          // is the honest rendering of that (ADR-0008).
                          if (result.nearby == true) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Icon(PhosphorIcons.mapPin(),
                                    size: 14, color: context.snout.greenInk),
                                const SizedBox(width: 4),
                                Text(
                                  'Usually seen around here',
                                  style: theme.textTheme.bodySmall
                                      ?.copyWith(color: context.snout.greenInk),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    Icon(PhosphorIcons.caretRight(),
                        color: context.snout.inkMuted),
                  ],
                ),
              ),
            ),
        if (weak) ...[
          const SizedBox(height: AppSpace.m),
          Container(
            padding: const EdgeInsets.only(top: 12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.snout.ink)),
            ),
            child: Text(
              'Not the same dog? Register them so they’re recognised next time.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: context.snout.ink,
              ),
            ),
          ),
          const SizedBox(height: AppSpace.m),
          _registerButton(context),
        ],
        const SizedBox(height: AppSpace.l),
        OutlinedButton.icon(
          onPressed: onReset,
          icon: Icon(PhosphorIcons.arrowClockwise()),
          label: const Text('Scan another dog'),
        ),
      ],
    );
  }
}

/// Shared CTA for both "we might not know this dog" paths (weak match and the
/// empty-gallery case) — same destination, same wording.
Widget _registerButton(BuildContext context) => FilledButton.icon(
  onPressed: () => context.go('/register'),
  icon: Icon(PhosphorIcons.heart()),
  label: const Text('Register this dog'),
);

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
        Icon(icon, size: 40, color: context.snout.inkMuted),
        const SizedBox(height: 12),
        Text(title,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: context.snout.inkMuted),
        ),
        const SizedBox(height: AppSpace.l),
        if (extraAction != null) ...[extraAction!, const SizedBox(height: 10)],
        OutlinedButton.icon(
          onPressed: onReset,
          icon: Icon(PhosphorIcons.arrowClockwise()),
          label: const Text('Try again'),
        ),
      ],
    );
  }
}
