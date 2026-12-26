import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/camera/camera_shot.dart';
import '../../../core/camera/snout_camera.dart';
import '../../../core/images/image_pipeline.dart';
import '../../../core/location/scan_place.dart';
import '../../../core/widgets/notebook/notebook_paper.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/supabase/refusal.dart';
import '../../../data/scan/scan_result.dart';
import '../../shell/application/tab_reset.dart';
import '../../shell/presentation/main_shell.dart';
import '../application/area_round.dart' show AreaUnread;
import '../application/scan_controller.dart';
import 'ask_place.dart';
import 'scan_result_view.dart';
import 'scan_wait.dart';
import '../../auth/presentation/account_sheet.dart';

/// How a scan's photo is located and where it came from (ADR-0029, ADR-0031).
/// [takenAt] is the shutter time of a camera shot, null for a gallery photo.
typedef _Where = ({
  ScanPlace? place,
  bool askLocation,
  ScanSource source,
  DateTime? takenAt,
});

const _Where _camera = (
  place: null,
  askLocation: true,
  source: ScanSource.camera,
  takenAt: null,
);

/// SCAN (S-05/S-06). Fit the dog in the frame, tap the shutter, and the
/// photo is scanned — the product's reason to exist.
///
/// The camera sits framed on the notebook page under a "Scan" bar, round 7's
/// look with round 8's controls (R9-7; spec 3.1 / S4); the scan's wait and result are their own page pushed over it (G2), so a
/// swipe back is "scan again" and the camera lets go while it is covered.
///
/// Two honesty notes that outrank any UI polish here:
///  1. Capture is **manual**: on iPhone the live chip says whether Apple
///     Vision sees a dog in frame, but it never shoots by itself, and on
///     Android there is no chip at all — the person decides when to shoot.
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
  bool _picking = false;

  /// The last scan was "Check it anyway": Try again asks the service again.
  bool _forced = false;

  /// How the shown photo is located: a camera shot asks the phone, a gallery
  /// photo brings its own EXIF place or none (ADR-0029). Kept so "Check it
  /// anyway" re-sends the same thing.
  _Where _where = _camera;
  AppLifecycleListener? _lifecycle;

  /// The wait/result page while it is up.
  Route<void>? _result;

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

  /// Scanning needs an account (ADR-0051): signed out, the shutter offers one
  /// and then scans the picture just taken.
  void _onCaptured(CameraShot shot) => unawaited(_scanCaptured(shot));

  /// A shot taken while a scan is already showing (a second tap on the
  /// shutter as the result page opens) is dropped: the page shows the first
  /// photo, so it must be the one scanned (L4).
  Future<void> _scanCaptured(CameraShot shot) async {
    if (_result != null) return;
    if (!await requireAccount(context, 'scan a dog') || !mounted) return;
    if (_result != null) return;
    await _scan(shot.bytes, (
      place: null,
      askLocation: true,
      source: ScanSource.camera,
      takenAt: shot.takenAt,
    ));
  }

  Future<void> _scan(
    Uint8List bytes,
    _Where where,
  ) async {
    if (!mounted) return;
    setState(() {
      _photo = bytes;
      _where = where;
      _forced = false;
    });
    _showResult(bytes);
    await ref.read(scanControllerProvider.notifier).analyze(
          bytes,
          place: where.place,
          askLocation: where.askLocation,
          askPlace: _askPlace,
          source: where.source,
        );
  }

  /// Pushes the wait/result page for [photo] over the camera (once).
  void _showResult(Uint8List photo) {
    if (_result != null) return;
    final route = CupertinoPageRoute<void>(
      settings: const RouteSettings(name: 'scan-result'),
      builder: (context) => Consumer(
        builder: (context, ref, _) => NotebookPaper(
          child: Scaffold(
            // Back chevron only: the page under it titles itself ("Which dog?").
            appBar: AppBar(),
            body: SafeArea(
              child: _ScanBody(
                photo: photo,
                takenAt: _where.takenAt,
                state: ref.watch(scanControllerProvider),
                onReset: _closeResult,
                onRetry: _retry,
                onCheckAnyway: _checkAnyway,
                // Only a camera scan can be a meet (ADR-0031).
                onConfirmMeet: _where.source == ScanSource.camera
                    ? ref.read(aiClientProvider).confirmMeet
                    : null,
                onConfirmPick: _where.source == ScanSource.camera
                    ? ref.read(aiClientProvider).confirmPick
                    : null,
                onChoosePlace: _choosePlace,
              ),
            ),
          ),
        ),
      ),
    );
    _result = route;
    // Swiped or tapped back, or closed by "Scan again": a fresh scan.
    unawaited(Navigator.of(context).push(route).whenComplete(() {
      if (identical(_result, route)) _reset();
    }));
  }

  /// Takes the result page away ("Scan again", the Scan tab tapped again).
  void _closeResult() {
    final route = _result;
    if (route == null) return;
    final navigator = route.navigator;
    if (navigator != null && route.isActive) {
      if (route.isCurrent) {
        navigator.pop();
      } else {
        navigator.removeRoute(route);
      }
    }
    _reset();
  }

  /// Neither the phone nor the photo says where the dog was.
  Future<ScanPlace?> _askPlace() async =>
      mounted ? askScanPlace(context) : null;

  /// Nobody knew where the dog was: the person puts the spot on the map and
  /// the photo is scanned again there.
  Future<void> _choosePlace() async {
    final photo = _photo;
    if (photo == null) return;
    final place = await _askPlace();
    if (place == null || !mounted) return;
    await _scan(photo, (
      place: place,
      askLocation: false,
      source: _where.source,
      takenAt: _where.takenAt,
    ));
  }

  /// The scan failed: the same photo, the same place, once more (M13). After
  /// "Check it anyway" that is the service again, not the phone's check the
  /// person overruled.
  Future<void> _retry() async {
    final photo = _photo;
    if (photo == null) return;
    if (_forced) return _checkAnyway();
    await _scan(photo, _where);
  }

  /// The phone said "no dog" but the person disagrees: ask the AI service.
  Future<void> _checkAnyway() async {
    final photo = _photo;
    if (photo == null) return;
    _forced = true;
    await ref
        .read(scanControllerProvider.notifier)
        .analyze(
          photo,
          place: _where.place,
          askLocation: _where.askLocation,
          askPlace: _askPlace,
          source: _where.source,
          forceServer: true,
        );
  }

  Future<void> _pickFromGallery() async {
    // Through the provider, not the top-level function (BUG-024): calling
    // `captureAndPrepare` directly made the gallery scan the one capture flow a
    // widget test could not drive, so the path most likely to regress was the
    // one with no test able to reach it. The provider still resolves to exactly
    // that function in production — every capture flow produces identical
    // processing (1280px/q80/EXIF-stripped) so a scan's embedding is comparable
    // to how the dog was registered. The gallery pick also reads the photo's own
    // EXIF place first and never asks where the phone is now (ADR-0029).
    // One picker at a time: a second tap while it opens did nothing useful.
    if (_picking) return;
    _picking = true;
    final ScanPhoto? picked;
    try {
      if (!await requireAccount(context, 'scan a dog') || !mounted) return;
      picked = await _openGallery();
    } finally {
      _picking = false;
    }
    if (picked == null) return;
    await _scan(
      picked.bytes,
      (
        place: picked.place,
        askLocation: false,
        source: ScanSource.gallery,
        takenAt: null,
      ),
    );
  }

  /// The picked photo, or null when none was picked or it couldn't be read.
  Future<ScanPhoto?> _openGallery() async {
    try {
      return await ref.read(scanGalleryPickProvider)();
    } catch (e) {
      // A photo that can't be decoded (a damaged file, a format the phone
      // won't convert) used to end the pick without a word (M15).
      debugPrint('scan: gallery photo not read ($e)');
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
          content: Text('That photo couldn’t be opened. Try another one, or take a photo.'),
        ));
      }
      return null;
    }
  }

  void _reset() {
    _result = null;
    ref.read(scanControllerProvider.notifier).reset();
    if (mounted) setState(() => _photo = null);
    _warmUp();
  }

  @override
  Widget build(BuildContext context) {
    // Tapping Scan again starts a fresh scan, whatever is showing.
    ref.onTabReset(ShellTab.scan, _closeResult);

    // The camera brings its own page: "Scan" in the bar, the viewfinder in
    // the page margins (R9-7).
    return SnoutCamera(
      mode: CameraMode.scan,
      onCaptured: _onCaptured,
      onPickGallery: () => unawaited(_pickFromGallery()),
    );
  }
}

class _ScanBody extends StatelessWidget {
  const _ScanBody({
    required this.photo,
    required this.state,
    required this.onReset,
    required this.onRetry,
    required this.onCheckAnyway,
    this.takenAt,
    this.onConfirmMeet,
    this.onConfirmPick,
    this.onChoosePlace,
  });

  final Uint8List photo;
  final DateTime? takenAt;
  final AsyncValue<ScanResult?> state;
  final VoidCallback onReset;
  final Future<void> Function() onRetry;
  final VoidCallback onCheckAnyway;
  final Future<MeetSlip?> Function(String dogId, String? scanId)? onConfirmMeet;
  final Future<PickAnswer> Function(String dogId, String? scanId)? onConfirmPick;
  final VoidCallback? onChoosePlace;

  @override
  Widget build(BuildContext context) {
    return state.when(
      loading: () => ScanWaitView(photo: photo),
      error: (error, _) => ScanStampView(
        photo: photo,
        stamp: 'NOT CHECKED',
        alarming: false,
        title: 'Sorry, something went wrong',
        subtitle: failureSubtitle(error),
        // "Try again" scans this photo again; only the second button drops
        // it. A photo that can't be read would fail the same way: there the
        // one button drops it.
        onReset: error is FormatException ? onReset : onRetry,
        extraAction: error is FormatException
            ? null
            : TextButton(
                onPressed: onReset,
                child: const Text('Use another photo'),
              ),
      ),
      data: (result) => result == null
          ? ScanWaitView(photo: photo)
          : ScanResultView(
              photo: photo,
              takenAt: takenAt,
              result: result,
              onReset: onReset,
              onRetry: onRetry,
              onConfirmMeet: onConfirmMeet,
              onConfirmPick: onConfirmPick,
              onChoosePlace: onChoosePlace,
              // The phone's own check can miss a dog the service would find
              // (ADR-0025), so its "no" can be overruled.
              rejectedAction: result.checkedOnDevice
                  ? TextButton(
                      onPressed: onCheckAnyway,
                      child: const Text('Check it anyway'),
                    )
                  : null,
            ),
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
String failureSubtitle(Object error) => switch (error) {
      AiClientException(:final message) => message,
      TimeoutException() =>
        'Snoutbook took too long to answer. Check your connection and try again.',
      AreaUnread() =>
        'We couldn’t load the dogs around here. Check your connection and try again.',
      FormatException() => 'This photo couldn’t be read. Try another one.',
      _ => refusalOf(error)?.message ?? 'Try again.',
    };
