import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/camera/camera_shot.dart';
import '../../../core/camera/dog_camera_page.dart';
import '../../../core/widgets/heading.dart';
import 'add_dog_photos_page.dart';
import '../../../core/camera/snout_camera.dart' show confirmDiscardDog;
import '../../../core/icons/phosphor_icons.dart';
import '../../../core/images/dog_vision.dart';
import '../../../core/images/key_frame.dart';
import '../../../core/location/place_trust.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/motion/springs.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/breed_field.dart';
import '../../../core/widgets/key_photo_framer.dart';
import '../../../core/widgets/large_title_scaffold.dart';
import '../../../core/widgets/notebook/notebook_paper.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../core/widgets/segmented_control.dart';
import '../../../data/ai_client/ai_client.dart'
    show KeyPhotoInReviewException, PhotoNotAllowedException;
import '../../../data/dogs/dog.dart';
import '../../../data/map/map_pin.dart';
import '../../comments/application/comment_filter.dart';
import '../../map/data/place_namer.dart' show PlaceNameWords;
import '../../map/presentation/location_picker.dart';
import '../../map/presentation/map_share.dart';
import '../../shell/presentation/name_sheet.dart';
import '../application/photo_upload_queue.dart';
import '../application/register_controller.dart';
import '../application/register_wizard_controller.dart';
import 'celebration.dart';
import '../../../core/format/text_limits.dart';
import '../../../core/widgets/field_name.dart';
import '../../../data/supabase/refusal.dart';

/// ADD DOG (round 8, spec §3.3–3.6, F-003): a full-screen modal over the
/// tabs. The album page (or, from a scan, the camera with the scan photo in
/// its strip) → the Details form, pushed → the celebration, presented.
/// Nothing is written until Add's single atomic batch, so backing out at any
/// point leaves zero public artifacts (AC2).
///
/// The route name the Details form and the celebration pop back to.
const kAddDogRouteName = 'add-dog';

/// The first page of Add dog: the photo picker page or the camera. Overridden
/// in tests, where there is no camera.
typedef AddDogOpener = Widget Function({
  required bool camera,
  required List<CameraShot> initial,
  required ValueChanged<List<CameraShot>> onNext,
  required VoidCallback onCancel,
  required ValueChanged<List<CameraShot>> onChanged,
  Key? key,
});

Widget _realOpener({
  required bool camera,
  required List<CameraShot> initial,
  required ValueChanged<List<CameraShot>> onNext,
  required VoidCallback onCancel,
  required ValueChanged<List<CameraShot>> onChanged,
  Key? key,
}) =>
    camera
        ? DogCameraPage(
            key: key,
            initial: initial,
            onNext: onNext,
            onCancel: onCancel,
            onChanged: onChanged,
          )
        : AddDogPhotosPage(
            key: key,
            initial: initial,
            onNext: onNext,
            onCancel: onCancel,
            onChanged: onChanged,
          );

final addDogOpenerProvider = Provider<AddDogOpener>((ref) => _realOpener);

/// A dog just added, for the celebration.
typedef AddedDog = ({
  String id,
  String name,
  Uint8List keyPhoto,
  KeyFrame? keyFrame,
});

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  /// A scan that was none of the dogs on file opens the camera with its
  /// photo in the strip (spec §3.2); Add dog itself opens the album (§3.3,
  /// Vortex's pick B).
  late bool _camera = ref.read(addDogPrefillProvider) != null;

  /// Bumped when the Details form closes, so the opener starts again from
  /// the draft's photos (the form can add, remove and reorder them).
  int _epoch = 0;

  NavigatorState get _nav => Navigator.of(context, rootNavigator: true);

  /// Details is open: a second tap on Next opens nothing more (L2).
  bool _onDetails = false;

  Future<void> _toDetails(List<CameraShot> shots) async {
    if (_onDetails) return;
    _onDetails = true;
    ref.read(registerWizardProvider.notifier).setShots(shots);
    try {
      await _nav.push(CupertinoPageRoute<void>(
        settings: const RouteSettings(name: 'add-dog-details'),
        builder: (_) =>
            NotebookPaper(child: RegisterDetailsScreen(onAdded: _celebrate)),
      ));
    } finally {
      _onDetails = false;
    }
    if (mounted) setState(() => _epoch++);
  }

  /// Back to Add dog's first page, closing anything over it.
  void _popToOpener() => _nav.popUntil(
      (r) => r.settings.name == kAddDogRouteName || r.isFirst);

  /// Closes Add dog: back to the tab it was opened from.
  void _close() {
    final router = GoRouter.of(context);
    _popToOpener();
    if (router.canPop()) {
      router.pop();
    } else {
      router.go('/scan');
    }
  }

  void _celebrate(AddedDog dog) {
    if (!mounted) return; // Add dog was closed while the dog was being saved
    final router = GoRouter.of(context);
    unawaited(_nav.push(PageRouteBuilder<void>(
      settings: const RouteSettings(name: 'add-dog-celebration'),
      transitionDuration: AppMotion.reduced(context)
          ? AppMotion.reducedFade
          : const Duration(milliseconds: 350),
      // Back is Done: under this page is the form of the dog just added,
      // which has nothing left to do.
      pageBuilder: (context, _, _) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _close();
        },
        child: CelebrationScreen(
          dogId: dog.id,
          dogName: dog.name,
          keyPhoto: dog.keyPhoto,
          keyFrame: dog.keyFrame,
          onOpenDog: () {
            _close();
            unawaited(router.push('/dog/${dog.id}'));
          },
          onAddAnother: () {
            _popToOpener();
            if (mounted) {
              setState(() {
                _camera = false;
                _epoch++;
              });
            }
          },
          onDone: _close,
        ),
      ),
      transitionsBuilder: (context, animation, _, child) {
        final curved =
            CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: AppMotion.reduced(context)
              ? child
              : ScaleTransition(
                  scale: Tween(begin: 0.96, end: 1.0).animate(curved),
                  child: child),
        );
      },
    )));
  }

  /// The opener's key and the photos it was opened with. The album and the
  /// camera ask before losing only the photos added on them, so a draft
  /// that came back from Details is asked about here (M1).
  String? _openedKey;
  List<CameraShot> _openedWith = const [];

  /// Leaving now would lose something the opener page doesn't ask about:
  /// photos it was opened with (other than a scan's own photo) or details.
  bool _wouldLose(WizardState w) {
    if (w.shots.any((s) => !_openedWith.contains(s))) return false; // it asks
    final scanPhoto = ref.read(addDogPrefillProvider)?.photo;
    return w.shots.any((s) => !identical(s.bytes, scanPhoto)) ||
        w.name.trim().isNotEmpty ||
        w.notes.trim().isNotEmpty;
  }

  Future<void> _cancel() async {
    if (_wouldLose(ref.read(registerWizardProvider)) &&
        !await confirmDiscardDog(context)) {
      return;
    }
    if (mounted) _close();
  }

  @override
  Widget build(BuildContext context) {
    // Keeps the draft alive while Add dog is open, and starts the opener
    // again for a fresh draft (after an Add).
    final draftId =
        ref.watch(registerWizardProvider.select((w) => w.draftId));
    final controller = ref.read(registerWizardProvider.notifier);
    final key = '$draftId/$_epoch/$_camera';
    if (key != _openedKey) {
      _openedKey = key;
      _openedWith = ref.read(registerWizardProvider).shots;
    }
    final ask = ref.watch(registerWizardProvider.select(_wouldLose));
    return PopScope(
      canPop: !ask,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_cancel());
      },
      child: ref.watch(addDogOpenerProvider)(
        key: ValueKey(key),
        camera: _camera,
        initial: _openedWith,
        onNext: _toDetails,
        onCancel: _cancel,
        onChanged: controller.setShots,
      ),
    );
  }
}

// --- The Details form (spec §3.4) -------------------------------------------

/// Words the form uses more than once.
abstract final class DetailsWords {
  static const title = 'New dog';
  static const name = 'Name';
  static const notes = 'Notes';
  static const notesHint = 'Markings, feeding spot…';
  static const earNotchInfo =
      'A small V cut in one ear: the dog has been sterilised.';
}

/// One screen, pushed from the camera or the album: photos, name, kind,
/// place, the map switch, about, breed, temperament, notes, and a pinned
/// `Add {name}`.
class RegisterDetailsScreen extends ConsumerStatefulWidget {
  const RegisterDetailsScreen({required this.onAdded, super.key});

  /// After a successful Add, with what the celebration shows.
  final ValueChanged<AddedDog> onAdded;

  @override
  ConsumerState<RegisterDetailsScreen> createState() =>
      _RegisterDetailsScreenState();
}

class _RegisterDetailsScreenState extends ConsumerState<RegisterDetailsScreen> {
  late final TextEditingController _name =
      TextEditingController(text: ref.read(registerWizardProvider).name);
  late final TextEditingController _notes =
      TextEditingController(text: ref.read(registerWizardProvider).notes);

  /// The draft as it was when Add was tapped. A successful Add starts a new,
  /// empty draft at once; the form keeps showing this one under the
  /// celebration instead of blanking.
  WizardState? _frozen;

  /// The key photo Register found waiting for review, marked until it is no
  /// longer in the draft (H3).
  Uint8List? _inReview;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(registerWizardProvider.notifier).openDetails();
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final wizard = ref.read(registerWizardProvider);
    if (_frozen != null || !wizard.canAdd) return;
    if (commentIsBlocked(wizard.name) || commentIsBlocked(wizard.notes)) {
      Haptics.warning();
      ScaffoldMessenger.of(context)
          .showSnackBar(_aboveAddBar(context, kDogWordsMessage));
      return;
    }
    setState(() => _frozen = wizard);
    final messenger = ScaffoldMessenger.of(context);
    final name = wizard.name.trim();
    try {
      // Every dog is added under a real name (R12).
      if (!await ensureDisplayName(context, ref)) {
        if (mounted) setState(() => _frozen = null);
        return;
      }
      final id = await ref
          .read(registerControllerProvider.notifier)
          .submit(wizard.toDraft());
      final saved = ref.read(registerProgressProvider);
      if (saved != null && saved.saved < saved.total) {
        messenger.showSnackBar(SnackBar(
          content: Text('Only ${saved.saved} of ${saved.total} photos were '
              'saved. You can add the rest from $name’s page.'),
        ));
      }
      widget.onAdded((
        id: id,
        name: name,
        keyPhoto: wizard.shots.first.bytes,
        keyFrame: wizard.effectiveKeyFrame,
      ));
    } on RegisterInProgress {
      // An Add started from an earlier Add dog screen is still running; this
      // screen's tap never started, so nothing would end its spinner (H2).
      if (mounted) {
        setState(() => _frozen = null);
        messenger.showSnackBar(_aboveAddBar(context,
            'Your last dog is still being added. Wait a moment, then tap Add.'));
      }
    } on KeyPhotoInReviewException {
      Haptics.error();
      // The key photo is held for review (P0451): it is marked, and another
      // one has to be the key (H3).
      if (mounted) {
        setState(() {
          _frozen = null;
          _inReview = wizard.shots.first.bytes;
        });
        messenger.showSnackBar(_aboveAddBar(
            context,
            '$name’s key photo is waiting for a quick review. Make another '
            'photo the key photo, then tap Add.'));
      }
    } on ChangesNotSaved catch (e) {
      Haptics.error();
      if (mounted) {
        setState(() => _frozen = null);
        // Not "choose another photo": the saved dog keeps its photos here.
        final why = e.cause is PhotoNotAllowedException
            ? null
            : refusalOf(e.cause)?.message;
        messenger.showSnackBar(_aboveAddBar(
            context,
            '$name is added. Your last changes may not be saved yet. '
            '${why ?? 'Check your connection and tap Add again, or make them on $name’s page.'}'));
      } else {
        // The form is gone, and the changes with it.
        messenger.showSnackBar(SnackBar(
          content: Text('$name is added, but your last changes may not be '
              'saved. Check them on $name’s page.'),
        ));
      }
    } catch (e) {
      Haptics.error();
      // The draft is intact and Add is the retry (AC6). A refusal says what
      // to change (H3); anything else is the connection.
      if (mounted) {
        messenger.showSnackBar(_aboveAddBar(
            context,
            refusalOf(e)?.message ??
                'Couldn’t add $name. Check your connection, or try again in a '
                    'few minutes. Your photos are still here.'));
      }
      if (mounted) setState(() => _frozen = null);
    }
  }

  Future<void> _openPlace(WizardState w) async {
    final controller = ref.read(registerWizardProvider.notifier);
    final picked = await showPlaceSheet(
      context,
      kind: w.kind ?? DogKind.street,
      dogName: w.name.trim(),
      startCell: w.homeCell,
      startSource: w.placeSource,
      startArea: w.areaLabel,
      startCity: w.city,
      startFound: w.found,
      startByHand: w.wordsByHand,
      onMap: w.onMap,
    );
    final cell = picked?.cell;
    if (picked == null || cell == null) return;
    controller.setPlace(
      areaLabel: picked.areaLabel,
      city: picked.city,
      cell: cell,
      source: picked.placeSource ?? PlaceSource.pinned,
      found: picked.found,
      wordsByHand: picked.wordsByHand,
    );
  }

  void _explainEarNotch() {
    unawaited(showCupertinoModalPopup<void>(
      context: context,
      builder: (context) => CupertinoActionSheet(
        title: const Text('Ear notch'),
        message: const Text(DetailsWords.earNotchInfo),
        cancelButton: CupertinoActionSheetAction(
          key: const Key('ear-notch-ok'),
          isDefaultAction: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(registerWizardProvider);
    final w = _frozen ?? live;
    final controller = ref.read(registerWizardProvider.notifier);
    final busy = _frozen != null;
    final t = context.snout;
    final theme = Theme.of(context);
    final name = w.name.trim();
    final kind = w.kind ?? DogKind.street;

    // With large text the choices stand under their name, as on Edit dog.
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    Widget about(String label, Widget control, {Widget? info}) {
      final title = Row(
        mainAxisSize: stacked ? MainAxisSize.min : MainAxisSize.max,
        children: [
          Flexible(child: Text(label, style: theme.textTheme.bodyMedium)),
          ?info,
        ],
      );
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [title, const SizedBox(height: 6), control],
              )
            : Row(
                children: [
                  SizedBox(width: 92, child: title),
                  Expanded(child: control),
                ],
              ),
      );
    }

    return LargeTitleScaffold(
      title: name.isEmpty ? DetailsWords.title : name,
      titleKey: const Key('details-title'),
      bottom: _AddBar(
        name: name,
        enabled: w.canAdd && !busy,
        busy: busy,
        onAdd: _add,
      ),
      slivers: [
        SliverToBoxAdapter(
          child: _PhotoStrip(wizard: w, enabled: !busy, inReview: _inReview),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 140),
          sliver: SliverList.list(children: [
            FieldName(DetailsWords.name, hintedBy: _name, child: TextField(
              key: const Key('register-name'),
              controller: _name,
              enabled: !busy,
              textCapitalization: TextCapitalization.words,
              inputFormatters: const [RuneLimitFormatter(kMaxNameLength)],
              style: theme.textTheme.headlineSmall,
              decoration: InputDecoration(
                hintText: DetailsWords.name,
                hintStyle:
                    theme.textTheme.headlineSmall?.copyWith(color: t.inkMuted),
                counterText: runeCounterText(w.name, kMaxNameLength),
              ),
              onChanged: controller.setName,
            )),
            const SizedBox(height: 12),
            NotebookSegmented<DogKind>(
              values: const [DogKind.street, DogKind.pet],
              labels: const ['Street dog', 'Pet'],
              selected: kind,
              segmentKeys: const [Key('kind-street'), Key('kind-pet')],
              onChanged: busy ? null : controller.setKind,
            ),
            const SizedBox(height: 16),
            LocationRow(
              onTap: busy ? null : () => unawaited(_openPlace(w)),
              dogName: name,
              areaLabel: w.areaLabel,
              city: w.city,
              cell: w.homeCell,
              source: w.placeSource,
              busy: w.locating,
            ),
            if (w.question != null && w.questionName != null) ...[
              const SizedBox(height: 8),
              PlaceQuestion(
                photoPlace: w.questionName!
                    .words(exact: w.namesTheSpot)
                    .area,
                otherPlace: w.areaLabel,
                dogName: name,
                onAnswer: (photo) =>
                    controller.answerConflict(pickQuestion: photo),
              ),
            ],
            const SizedBox(height: 8),
            MapShowToggle(
              kind: kind,
              value: w.onMap,
              switchKey: const Key('register-map-switch'),
              onChanged: (on) async {
                if (on &&
                    kind == DogKind.pet &&
                    !await confirmPetOnMap(context)) {
                  return;
                }
                controller.setShowOnMap(on);
              },
            ),
            const SizedBox(height: 20),
            Heading(Text(
              'ABOUT ${name.isEmpty ? 'THIS DOG' : name.toUpperCase()}',
              style: theme.textTheme.labelSmall?.copyWith(color: t.inkMuted),
            )),
            const SizedBox(height: 10),
            about(
              'Sex',
              NotebookSegmented<String>(
                question: 'Sex',
                values: const ['male', 'female', 'unknown'],
                labels: const ['Male', 'Female', '?'],
                selected: w.sex,
                segmentKeys: const [
                  Key('sex-male'),
                  Key('sex-female'),
                  Key('sex-unknown')
                ],
                onChanged: busy ? null : controller.setSex,
              ),
            ),
            about(
              'Age',
              NotebookSegmented<String>(
                question: 'Age',
                values: const ['puppy', 'adult', 'senior', 'unknown'],
                labels: const ['Puppy', 'Adult', 'Senior', '?'],
                selected: w.ageBand,
                segmentKeys: const [
                  Key('age-puppy'),
                  Key('age-adult'),
                  Key('age-senior'),
                  Key('age-unknown')
                ],
                onChanged: busy ? null : controller.setAgeBand,
              ),
            ),
            about(
              'Ear notch',
              info: SizedBox.square(
                dimension: 44,
                child: IconButton(
                  key: const Key('ear-notch-info'),
                  tooltip: 'Ear notch',
                  padding: EdgeInsets.zero,
                  icon: Icon(PhosphorIcons.info(), size: 18, color: t.inkMuted),
                  onPressed: _explainEarNotch,
                ),
              ),
              NotebookSegmented<String>(
                question: 'Ear notch',
                values: const ['yes', 'no', 'unsure'],
                labels: const ['Yes', 'No', '?'],
                selected: w.earNotch,
                segmentKeys: const [
                  Key('ear-yes'),
                  Key('ear-no'),
                  Key('ear-unsure')
                ],
                onChanged: busy ? null : controller.setEarNotch,
              ),
            ),
            about(
              'Collar',
              NotebookSegmented<String>(
                question: 'Collar',
                values: const ['yes', 'no', 'unsure'],
                labels: const ['Yes', 'No', '?'],
                selected: w.collar,
                segmentKeys: const [
                  Key('collar-yes'),
                  Key('collar-no'),
                  Key('collar-unsure')
                ],
                onChanged: busy ? null : controller.setCollar,
              ),
            ),
            const SizedBox(height: 6),
            BreedField(
              value: w.breedLabel,
              suggestedLabel: w.breedSuggestion?.label,
              loading: w.breedSuggestionLoading,
              onChanged: controller.setBreedLabel,
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tag in kTemperamentVocab)
                  _TagChip(
                    key: Key('tag-$tag'),
                    label: tagLabel(tag),
                    selected: w.temperamentTags.contains(tag),
                    onTap: busy
                        ? null
                        : () => controller.toggleTemperamentTag(tag),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            FieldName(DetailsWords.notes, child: TextField(
              key: const Key('register-notes'),
              controller: _notes,
              enabled: !busy,
              minLines: 1,
              maxLines: 6,
              inputFormatters: const [RuneLimitFormatter(kMaxNotesLength)],
              decoration: InputDecoration(
                hintText: DetailsWords.notesHint,
                counterText: runeCounterText(w.notes, kMaxNotesLength),
              ),
              onChanged: controller.setNotes,
            )),
          ]),
        ),
      ],
    );
  }
}

/// A temperament tag's words (spec §3.4).
String tagLabel(String tag) => switch (tag) {
      'food-loving' => 'Food-loving',
      'keeps-distance' => 'Keeps distance',
      'avoid' => 'Avoid',
      _ => '${tag[0].toUpperCase()}${tag.substring(1)}',
    };

/// A multi-select chip: highlighter when on, a press scales it 0.95 -> 1
/// with a selection haptic.
class _TagChip extends StatefulWidget {
  const _TagChip(
      {required this.label, required this.selected, this.onTap, super.key});

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  State<_TagChip> createState() => _TagChipState();
}

class _TagChipState extends State<_TagChip> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final on = widget.selected;
    return Semantics(
      button: true,
      selected: on,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null ? null : (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onTap == null
            ? null
            : () {
                setState(() => _down = false);
                Haptics.selection();
                widget.onTap!();
              },
        child: AnimatedScale(
          scale: _down ? 0.95 : 1,
          duration: AppMotion.durationOf(context, AppSprings.quick),
          curve: AppMotion.curveOf(context, AppSprings.quick),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: on ? t.highlighter : t.raised,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: on ? t.ink : t.rule),
            ),
            // As wide as its word: `alignment` on the box would fill the row.
            child: Center(
              widthFactor: 1,
              child: Text(
                widget.label,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: on ? t.onHighlighter : t.ink),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --- Photos strip -------------------------------------------------------------

/// The tag a photo Vision flags gets (no sentence).
String? verdictTag(DogCheck? check) => switch (check?.verdict) {
      DogVerdict.noDog => 'NO DOG?',
      DogVerdict.tooSmall => 'TOO SMALL',
      DogVerdict.tooBlurry => 'BLURRY',
      _ => null,
    };

/// 96 pt photos, the KEY one first; the last tile `+` reopens the camera
/// with the strip. Long-press a photo: Make key, Frame, Remove.
class _PhotoStrip extends ConsumerWidget {
  const _PhotoStrip(
      {required this.wizard, required this.enabled, this.inReview});

  final WizardState wizard;
  final bool enabled;

  /// The photo Register found waiting for review, if any (H3).
  final Uint8List? inReview;

  static const size = 96.0;

  Future<void> _more(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(registerWizardProvider.notifier);
    final before = wizard.shots;
    final (:shots, next: _) = await openDogCamera(context,
        initial: before, onChanged: controller.setShots);
    // Back keeps the new photos too; nothing taken is lost.
    controller.setShots(shots);
  }

  Future<void> _menu(BuildContext context, WidgetRef ref, int i) async {
    Haptics.medium();
    final controller = ref.read(registerWizardProvider.notifier);
    final action = await showCupertinoModalPopup<String>(
      context: context,
      builder: (context) => CupertinoActionSheet(
        actions: [
          if (i > 0)
            CupertinoActionSheetAction(
              key: const Key('photo-make-key'),
              onPressed: () => Navigator.of(context).pop('key'),
              child: const Text('Make key'),
            ),
          CupertinoActionSheetAction(
            key: const Key('photo-frame'),
            onPressed: () => Navigator.of(context).pop('frame'),
            child: const Text('Frame'),
          ),
          CupertinoActionSheetAction(
            key: const Key('photo-remove'),
            isDestructiveAction: true,
            onPressed: () => Navigator.of(context).pop('remove'),
            child: const Text('Remove'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ),
    );
    if (!context.mounted) return;
    switch (action) {
      case 'key':
        controller.setKeyPhoto(i);
      case 'remove':
        controller.removeBodyPhoto(i);
      case 'frame':
        final w = ref.read(registerWizardProvider);
        final initial = w.frameOf(i), fallback = w.defaultFrameOf(i);
        if (initial == null || fallback == null) return;
        final frame = await showKeyPhotoFramer(context,
            bytes: w.shots[i].bytes, initial: initial, fallback: fallback);
        if (frame != null) controller.setFrame(i, frame);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shots = wizard.shots;
    final canAddMore = shots.length < WizardState.maxBodyPhotos;
    return SizedBox(
      height: size + 24,
      child: ListView(
        key: const Key('photo-strip'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        children: [
          for (var i = 0; i < shots.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: _StripPhoto(
                key: Key('strip-photo-$i'),
                bytes: shots[i].bytes,
                frame: wizard.frameOf(i),
                number: i + 1,
                tag: identical(shots[i].bytes, inReview)
                    ? 'IN REVIEW'
                    : verdictTag(wizard.checkOf(i)),
                onLongPress:
                    enabled ? () => unawaited(_menu(context, ref, i)) : null,
              ),
            ),
          if (canAddMore)
            _AddTile(
                onTap: enabled ? () => unawaited(_more(context, ref)) : null),
        ],
      ),
    );
  }
}

class _StripPhoto extends StatelessWidget {
  const _StripPhoto({
    required this.bytes,
    required this.frame,
    required this.number,
    required this.tag,
    this.onLongPress,
    super.key,
  });

  final Uint8List bytes;
  final KeyFrame? frame;

  /// 1 is the key photo.
  final int number;
  final String? tag;
  bool get isKey => number == 1;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final label = Theme.of(context).textTheme.labelSmall;
    // One node: the picture, its tags and how its upload goes.
    return MergeSemantics(
      child: Semantics(
        image: true,
        label: [isKey ? 'Key photo, Dog photo' : 'Dog photo $number', ?tag]
            .join(', '),
        // Holding a photo down is hard to find by ear: an action of its own.
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Make key, frame or remove'):
              ?onLongPress,
        },
        child: GestureDetector(
          onLongPress: onLongPress,
          child: SizedBox.square(
            dimension: _PhotoStrip.size,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: t.ink, width: isKey ? 2 : 1),
                    ),
                    child: FramedPhoto(bytes: bytes, frame: frame),
                  ),
                ),
                if (isKey)
                  Positioned(
                    top: -6,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Transform.rotate(
                        angle: -0.04,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 1),
                          color: t.highlighter.withValues(alpha: 0.9),
                          child: Text('KEY',
                              semanticsLabel: '',
                              style: label?.copyWith(
                                  fontSize: 10, color: t.onHighlighter)),
                        ),
                      ),
                    ),
                  ),
                if (tag != null)
                  Positioned(
                    left: 4,
                    bottom: 4,
                    child: Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      decoration: BoxDecoration(
                        color: t.tomato,
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: Text(tag!,
                          semanticsLabel: '',
                          style: label?.copyWith(fontSize: 9, color: t.paper)),
                    ),
                  ),
                Positioned(right: 4, top: 4, child: _UploadMark(bytes: bytes)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Semantics(
      button: true,
      label: 'Add photos',
      child: InkWell(
        key: const Key('strip-add'),
        onTap: onTap,
        // A dashed pencil box with a drawn plus: room for another (R9-10).
        child: PencilBorder(
          seed: 'strip-add',
          shape: PencilShape.rect,
          color: t.inkMuted,
          width: 1.4,
          passes: 1,
          radius: 2,
          dash: (6, 4),
          child: SizedBox.square(
            dimension: _PhotoStrip.size,
            child: Center(
              child: PencilGlyphIcon(PencilGlyph.plus, color: t.ink),
            ),
          ),
        ),
      ),
    );
  }
}

/// A photo's early upload, as a small mark on its tile (ADR-0045).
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
            dimension: 10,
            child: CircularProgressIndicator(
                strokeWidth: 1.5, color: t.inkMuted),
          ),
          'Uploading',
        ),
      PhotoUploadStatus.done =>
        (Icon(PhosphorIcons.check(), size: 12, color: t.greenInk), 'Uploaded'),
      PhotoUploadStatus.failed => (
          Icon(PhosphorIcons.wifiSlash(), size: 12, color: t.inkMuted),
          'Will upload when you add the dog',
        ),
    };
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Container(
        width: 18,
        height: 18,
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

// --- Add ----------------------------------------------------------------------

/// Pinned above the home indicator: the yellow `Add {name}` button with a
/// mint `+10` chip, 40% until the form is complete. The chip pulses once
/// (1 -> 1.12 -> 1) with a light impact when the button lights up.
/// A message over the Details form, floating clear of the pinned Add bar:
/// at the bottom edge it would cover Add, which is the retry (AC6).
SnackBar _aboveAddBar(BuildContext context, String text) => SnackBar(
      content: Text(text),
      behavior: SnackBarBehavior.floating,
      margin: EdgeInsets.fromLTRB(16, 0, 16,
          _AddBar.height + MediaQuery.paddingOf(context).bottom + 8),
    );

class _AddBar extends StatefulWidget {
  const _AddBar({
    required this.name,
    required this.enabled,
    required this.busy,
    required this.onAdd,
  });

  static const _pad = 10.0;
  static const _button = 54.0;

  /// The bar's height above the safe area.
  static const height = _pad * 2 + _button;

  final String name;
  final bool enabled;
  final bool busy;
  final VoidCallback onAdd;

  @override
  State<_AddBar> createState() => _AddBarState();
}

class _AddBarState extends State<_AddBar> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 320));
  late final Animation<double> _scale = TweenSequence([
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.12), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 1.12, end: 1.0), weight: 1),
  ]).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeOut));

  @override
  void didUpdateWidget(_AddBar old) {
    super.didUpdateWidget(old);
    if (widget.enabled && !old.enabled && !widget.busy) {
      Haptics.light();
      if (!AppMotion.reduced(context)) unawaited(_pulse.forward(from: 0));
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final label = widget.name.isEmpty ? 'Add' : 'Add ${widget.name}';
    return Container(
      color: t.paper,
      padding: EdgeInsets.fromLTRB(20, _AddBar._pad, 20,
          _AddBar._pad + MediaQuery.paddingOf(context).bottom),
      child: Opacity(
        opacity: widget.enabled || widget.busy ? 1 : 0.4,
        child: Semantics(
          button: true,
          enabled: widget.enabled,
          label: label,
          onTap: widget.enabled ? widget.onAdd : null,
          excludeSemantics: true,
          child: GestureDetector(
            key: const Key('register-add'),
            onTap: widget.enabled ? widget.onAdd : null,
            child: Container(
              height: _AddBar._button,
              decoration: BoxDecoration(
                color: t.highlighter,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: t.ink, width: 1.5),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              // The bar stays one line high.
              child: MediaQuery.withClampedTextScaling(maxScaleFactor: 2, child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (widget.busy)
                    SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: t.onHighlighter),
                    )
                  else
                    Flexible(
                      child: Text(
                        label,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(color: t.onHighlighter),
                      ),
                    ),
                  const SizedBox(width: 10),
                  ScaleTransition(
                    scale: _scale,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: t.mint,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text('+10',
                          style: theme.textTheme.labelSmall
                              ?.copyWith(color: t.ink)),
                    ),
                  ),
                ],
              )),
            ),
          ),
        ),
      ),
    );
  }
}
