import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/images/dog_vision.dart';
import '../../../core/images/key_frame.dart';
import '../../../core/images/lost_photo.dart';
import '../../../core/location/geohash.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/breeds/breed_labels.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin.dart';
import '../../auth/application/auth_controller.dart';
import 'photo_upload_queue.dart';

/// F003-T6: the duplicate-guard hook point. Inert until M3, when F-011 wires
/// the real `/v1/analyze` call behind it — the wizard already has the call
/// point (first body photo added) and the UI slot (photos step banner).
const bool kDuplicateGuardEnabled = false;

/// The wizard's steps, in order (S-07a–d).
enum WizardStep { photos, details, confirm }

/// Everything the wizard holds before confirm. Immutable; lives only in memory
/// — abandoning the wizard (back out, kill the app) discards it and leaves
/// zero public artifacts (F-003 AC2). Its photos are sent early, as drafts no
/// one else can read (ADR-0045); they become the dog's only in the confirm
/// step's single atomic batch.
class WizardState {
  const WizardState({
    this.step = WizardStep.photos,
    this.bodyPhotos = const [],
    this.name = '',
    this.sex = 'unknown',
    this.ageBand = 'adult',
    this.earNotch = 'unsure',
    this.collar = 'unsure',
    this.temperamentTags = const [],
    this.notes = '',
    this.areaLabel = '',
    this.city = '',
    this.homeCell,
    this.homeSource,
    this.placeReady = false,
    this.breedLabel,
    this.breedSuggestion,
    this.breedSuggestionLoading = false,
    this.breedChosenByUser = false,
    this.kind,
    this.showOnMap,
    this.draftId = '',
    this.photoChecks = const [],
    this.keyIndex = 0,
    this.frames = const [],
  });

  final WizardStep step;

  /// The id this dog will be saved under ([newDogId]), fixed for the life of
  /// the draft so registering it twice can only ever write one dog.
  final String draftId;
  final List<Uint8List> bodyPhotos;

  /// The phone's own look at each of [bodyPhotos] (ADR-0025), same order;
  /// null while it is still looking.
  final List<DogCheck?> photoChecks;

  /// Which of [bodyPhotos] is the key photo, the one people see first.
  final int keyIndex;

  /// The frame the registrant set on each photo, in [bodyPhotos] order; null
  /// where they haven't framed it. Framing and choosing the key photo are
  /// separate: changing the key photo keeps every frame.
  final List<KeyFrame?> frames;

  DogCheck? checkOf(int i) => i < photoChecks.length ? photoChecks[i] : null;

  /// The frame the registrant set on photo [i]; null until they do.
  KeyFrame? setFrameOf(int i) => i < frames.length ? frames[i] : null;

  /// Photo [i]'s frame: the registrant's, or else [defaultFrameOf].
  KeyFrame? frameOf(int i) => setFrameOf(i) ?? defaultFrameOf(i);

  /// The largest frame of photo [i]'s orientation centred on the dog's face
  /// (or the middle when the phone found none). What "Reset" goes back to.
  KeyFrame? defaultFrameOf(int i) {
    if (i < 0 || i >= bodyPhotos.length) return null;
    final size = jpegSize(bodyPhotos[i]);
    if (size == null) return null;
    final face = checkOf(i)?.face;
    return KeyFrame.around(size.width, size.height,
        focusX: face?.x ?? 0.5, focusY: face?.y ?? 0.5);
  }

  /// The key photo's frame.
  KeyFrame? get effectiveKeyFrame => frameOf(keyIndex);

  final String name;
  final String sex;
  final String ageBand;
  final String earNotch;
  final String collar;
  final List<String> temperamentTags;
  final String notes;
  final String areaLabel;
  final String city;

  /// Where the dog lives, as the location picker reports it: the cell at the
  /// kind's precision (the map pin, and its first five characters the ~5 km
  /// area), how it was set (`HomeSource`), and whether it can be saved.
  final String? homeCell;
  final String? homeSource;
  final bool placeReady;

  /// The breed the registrant is going with — a slug from
  /// [kBreedDisplayNames], or null while nothing has been chosen or suggested.
  /// This is the field that gets written; [breedSuggestion] only ever
  /// *proposes* a value into it.
  final String? breedLabel;

  /// The AI's read of [bodyPhotos], kept alongside the chosen label so the UI
  /// can say where the pre-filled value came from and show what it was.
  /// Null means no suggestion — never "no breed".
  final BreedSuggestion? breedSuggestion;
  final bool breedSuggestionLoading;

  /// True once the registrant has picked a breed themselves. Distinct from
  /// "there is a value in the field": a label a person actively chose must
  /// survive a later, better suggestion, and one that merely arrived from the
  /// model should be replaced by a fresher read of more photos.
  final bool breedChosenByUser;

  /// Street dog or pet (ADR-0023). Asked on the details step and required:
  /// it decides whether the dog starts on the map, so the app never guesses.
  final DogKind? kind;

  /// The registrant's own answer to "Show on the map"; null until they touch
  /// it, when the kind's default applies.
  final bool? showOnMap;

  /// Whether the dog goes on the map when registered.
  bool get onMap =>
      kind != null && (showOnMap ?? kind!.onMapByDefault);

  static const int maxBodyPhotos = 5;

  /// Gate for the Next button, per step. Kept here (not in the widget) so the
  /// state machine is unit-testable without pumping a single widget.
  bool get canProceed => switch (step) {
        // At least one photo: a profile the scanner can't recognize anyone
        // from isn't an identity. 2–5 recommended in UI copy.
        WizardStep.photos => bodyPhotos.isNotEmpty,
        WizardStep.details =>
          nameValid && notesValid && kind != null && placeReady,
        WizardStep.confirm => true,
      };

  bool get nameValid {
    final trimmed = name.trim();
    return trimmed.isNotEmpty && trimmed.length <= 40;
  }

  bool get notesValid => notes.trim().length <= 280;

  /// The draft to register. The place from the picker is the map pin (if
  /// the dog goes on the map), and its first five characters the dog's ~5 km
  /// area, so one place serves both.
  DogDraft toDraft() => DogDraft(
        details: DogDetails(
          name: name.trim(),
          sex: sex,
          ageBand: ageBand,
          earNotch: earNotch,
          collar: collar,
          temperamentTags: temperamentTags,
          notes: notes.trim().isEmpty ? null : notes.trim(),
          areaLabel: areaLabel.trim().isEmpty ? null : areaLabel.trim(),
          city: city.trim().isEmpty ? null : city.trim(),
          // Only a label this build recognises is persisted — the write path
          // must never be the thing that puts an unjoinable breed on a dog.
          breedLabel: isKnownBreedLabel(breedLabel) ? breedLabel : null,
          kind: kind,
        ),
        // The key photo goes first: it commits with the dog (registerDog).
        bodyPhotos: [
          if (keyIndex < bodyPhotos.length) bodyPhotos[keyIndex],
          for (var i = 0; i < bodyPhotos.length; i++)
            if (i != keyIndex) bodyPhotos[i],
        ],
        keyFrame: effectiveKeyFrame,
        photoFrames: [
          if (keyIndex < bodyPhotos.length) frameOf(keyIndex),
          for (var i = 0; i < bodyPhotos.length; i++)
            if (i != keyIndex) frameOf(i),
        ],
        // A kind change re-reports the place at the new precision; until it
        // does, a longer cell is cut down and a shorter one is no pin.
        pinCell: onMap && homeCell != null && homeCell!.length >= kind!.pinPrecision
            ? homeCell!.substring(0, kind!.pinPrecision)
            : null,
        geohash: homeCell?.substring(0, kGeohashPrecision),
        homeSource: homeCell == null ? null : homeSource,
        dogId: draftId.isEmpty ? null : draftId,
      );

  WizardState copyWith({
    WizardStep? step,
    List<Uint8List>? bodyPhotos,
    String? name,
    String? sex,
    String? ageBand,
    String? earNotch,
    String? collar,
    List<String>? temperamentTags,
    String? notes,
    String? areaLabel,
    String? city,
    String? homeCell,
    String? homeSource,
    bool? placeReady,
    bool resetHome = false,
    String? breedLabel,
    BreedSuggestion? breedSuggestion,
    bool? breedSuggestionLoading,
    bool? breedChosenByUser,
    DogKind? kind,
    bool? showOnMap,
    bool resetShowOnMap = false,
    List<DogCheck?>? photoChecks,
    int? keyIndex,
    List<KeyFrame?>? frames,
  }) =>
      WizardState(
        step: step ?? this.step,
        bodyPhotos: bodyPhotos ?? this.bodyPhotos,
        name: name ?? this.name,
        sex: sex ?? this.sex,
        ageBand: ageBand ?? this.ageBand,
        earNotch: earNotch ?? this.earNotch,
        collar: collar ?? this.collar,
        temperamentTags: temperamentTags ?? this.temperamentTags,
        notes: notes ?? this.notes,
        areaLabel: areaLabel ?? this.areaLabel,
        city: city ?? this.city,
        homeCell: resetHome ? homeCell : (homeCell ?? this.homeCell),
        homeSource: resetHome ? homeSource : (homeSource ?? this.homeSource),
        placeReady: placeReady ?? this.placeReady,
        breedLabel: breedLabel ?? this.breedLabel,
        breedSuggestion: breedSuggestion ?? this.breedSuggestion,
        breedSuggestionLoading:
            breedSuggestionLoading ?? this.breedSuggestionLoading,
        breedChosenByUser: breedChosenByUser ?? this.breedChosenByUser,
        kind: kind ?? this.kind,
        showOnMap: resetShowOnMap ? null : (showOnMap ?? this.showOnMap),
        draftId: draftId,
        photoChecks: photoChecks ?? this.photoChecks,
        keyIndex: keyIndex ?? this.keyIndex,
        frames: frames ?? this.frames,
      );
}

/// The wizard state machine (F003-T1). autoDispose = leaving the wizard route
/// discards the draft — abandonment is the *default*, publishing is the
/// exception that takes an explicit confirm.
///
/// Add dog is a tab, and the shell keeps a tab's screen alive, so autoDispose
/// alone never fires there: a registered draft stayed on the confirm step and
/// a second tap saved it again (two Fofos, 2026-11-16). [RegisterController]
/// therefore resets this provider itself after a successful register.
class RegisterWizardController extends Notifier<WizardState> {
  @override
  WizardState build() {
    // A camera photo Android took away by stopping the app comes back here.
    // Whether it arrives before or after the wizard opens.
    void takeLost() {
      final lost = ref.read(lostPhotoProvider.notifier).take();
      if (lost != null) addBodyPhoto(lost);
    }

    ref.listen(lostPhotoProvider, (_, photo) {
      if (photo != null) takeLost();
    });
    if (ref.read(lostPhotoProvider) != null) {
      Future.microtask(() {
        if (ref.mounted) takeLost();
      });
    }

    final prefill = ref.watch(addDogPrefillProvider);
    // Every photo of this draft is sent as it is picked (ADR-0045). Leaving
    // the draft without registering (tab reset, a new prefill, sign-out)
    // deletes them; a register tells the queue first, so this is a no-op then.
    final uploads = ref.read(photoUploadQueueProvider);
    final draftId = newDogId();
    ref.onDispose(() => unawaited(uploads.discardDraft(draftId)));
    if (prefill == null) return WizardState(draftId: draftId);
    Future.microtask(() {
      if (!ref.mounted) return;
      _upload(prefill.photo);
      unawaited(_check(prefill.photo));
    });
    return WizardState(
      draftId: draftId,
      bodyPhotos: [prefill.photo],
      homeCell: prefill.cell,
      homeSource: prefill.cell == null ? null : prefill.source,
    );
  }

  void next() {
    if (!state.canProceed) return;
    final steps = WizardStep.values;
    final i = steps.indexOf(state.step);
    if (i < steps.length - 1) state = state.copyWith(step: steps[i + 1]);
    // The details step is where the breed field is, so that is where the guess
    // has to be ready: ask as the person leaves the photos step.
    if (state.step == WizardStep.details) unawaited(suggestBreed());
  }

  /// Asks the AI service what the captured photos look like and pre-fills the
  /// breed field with the answer.
  ///
  /// Never surfaces a failure: [AiClient.suggestBreed] returns null on every
  /// error path, and a null suggestion simply leaves the field for the person
  /// to fill in. A registration must never be blocked, slowed, or made to look
  /// broken by a description the registrant can supply themselves.
  ///
  /// A suggestion never overwrites a breed the registrant already chose — the
  /// person outranks the model on their own dog.
  Future<void> suggestBreed() async {
    final photos = state.bodyPhotos;
    if (photos.isEmpty || state.breedSuggestionLoading) return;

    state = state.copyWith(breedSuggestionLoading: true);
    final suggestion = await ref.read(aiClientProvider).suggestBreed(photos);
    // The wizard is autoDispose: backing out mid-request disposes this
    // notifier, and writing to a disposed notifier throws.
    if (!ref.mounted) return;

    state = state.copyWith(
      // A breed the registrant picked themselves is never overwritten.
      breedLabel: state.breedChosenByUser
          ? state.breedLabel
          : (suggestion?.label ?? state.breedLabel),
      breedSuggestion: suggestion,
      breedSuggestionLoading: false,
    );
  }

  void setBreedLabel(String label) =>
      state = state.copyWith(breedLabel: label, breedChosenByUser: true);

  void back() {
    final steps = WizardStep.values;
    final i = steps.indexOf(state.step);
    if (i > 0) state = state.copyWith(step: steps[i - 1]);
  }

  void addBodyPhoto(Uint8List bytes) {
    if (state.bodyPhotos.length >= WizardState.maxBodyPhotos) return;
    state = state.copyWith(
      bodyPhotos: [...state.bodyPhotos, bytes],
      photoChecks: [
        ...List<DogCheck?>.generate(
            state.bodyPhotos.length, state.checkOf),
        null,
      ],
      frames: [
        ...List<KeyFrame?>.generate(
            state.bodyPhotos.length, state.setFrameOf),
        null,
      ],
    );
    _upload(bytes);
    unawaited(_check(bytes));
    if (kDuplicateGuardEnabled && state.bodyPhotos.length == 1) {
      // F003-T6 call point: M3 posts the first photo to /v1/analyze here and
      // surfaces "this dog might already be registered" in the photos step.
    }
  }

  /// Asks the phone whether [bytes] shows a dog (never throws, ~0.5 s), and
  /// files the answer against that photo wherever it has moved to since.
  Future<void> _check(Uint8List bytes) async {
    final check = await ref.read(dogVisionProvider).check(bytes);
    if (!ref.mounted) return;
    final i = state.bodyPhotos.indexWhere((p) => identical(p, bytes));
    if (i < 0) return;
    final checks = List<DogCheck?>.generate(
        state.bodyPhotos.length, state.checkOf);
    checks[i] = check;
    state = state.copyWith(photoChecks: checks);
  }

  /// Starts sending [bytes] to the server, if someone is signed in.
  void _upload(Uint8List bytes) {
    final uid = ref.read(authControllerProvider).value?.uid;
    if (uid == null) return;
    ref
        .read(photoUploadQueueProvider)
        .start(state.draftId, bytes, uploadedBy: uid);
  }

  void removeBodyPhoto(int index) {
    if (index < 0 || index >= state.bodyPhotos.length) return;
    ref
        .read(photoUploadQueueProvider)
        .remove(state.draftId, state.bodyPhotos[index]);
    final photos = [...state.bodyPhotos]..removeAt(index);
    final checks =
        List<DogCheck?>.generate(state.bodyPhotos.length, state.checkOf)
          ..removeAt(index);
    final frames =
        List<KeyFrame?>.generate(state.bodyPhotos.length, state.setFrameOf)
          ..removeAt(index);
    final key = state.keyIndex;
    state = state.copyWith(
      bodyPhotos: photos,
      photoChecks: checks,
      frames: frames,
      keyIndex: index < key ? key - 1 : (index == key ? 0 : key),
    );
  }

  /// Makes photo [index] the key photo. Its frame, and every other, stays.
  void setKeyPhoto(int index) {
    if (index == state.keyIndex || index >= state.bodyPhotos.length) return;
    state = state.copyWith(keyIndex: index);
  }

  /// Frames photo [index].
  void setFrame(int index, KeyFrame frame) {
    if (index < 0 || index >= state.bodyPhotos.length) return;
    final frames =
        List<KeyFrame?>.generate(state.bodyPhotos.length, state.setFrameOf);
    frames[index] = frame;
    state = state.copyWith(frames: frames);
  }

  void setName(String v) => state = state.copyWith(name: v);
  void setSex(String v) => state = state.copyWith(sex: v);
  void setAgeBand(String v) => state = state.copyWith(ageBand: v);
  void setEarNotch(String v) => state = state.copyWith(earNotch: v);
  void setCollar(String v) => state = state.copyWith(collar: v);
  void setNotes(String v) => state = state.copyWith(notes: v);

  /// What the location picker reports. A place without a source is the one
  /// already held (the picker re-opened on it), so its source stays.
  void setPlace({
    required String areaLabel,
    required String city,
    required String? cell,
    required String? source,
    required bool ready,
  }) =>
      state = state.copyWith(
        areaLabel: areaLabel,
        city: city,
        resetHome: true,
        homeCell: cell,
        homeSource: cell == null ? null : (source ?? state.homeSource),
        placeReady: ready,
      );

  /// A new kind brings back that kind's map default: a pet never inherits a
  /// "show" that was meant for a street dog.
  void setKind(DogKind v) =>
      state = state.copyWith(kind: v, resetShowOnMap: true);
  void setShowOnMap(bool v) => state = state.copyWith(showOnMap: v);

  void toggleTemperamentTag(String tag) {
    final tags = [...state.temperamentTags];
    tags.contains(tag) ? tags.remove(tag) : tags.add(tag);
    state = state.copyWith(temperamentTags: tags);
  }
}

final registerWizardProvider =
    NotifierProvider.autoDispose<RegisterWizardController, WizardState>(
        RegisterWizardController.new);

/// What a scan that was none of the dogs on file starts Add dog with: its
/// photo, where the dog was seen, and the scan to link to the new dog
/// (ADR-0038). Setting it starts a fresh draft, also when nothing in it
/// differs from the last one: each is only equal to itself.
class AddDogPrefill {
  const AddDogPrefill({
    required this.photo,
    this.cell,
    this.source,
    this.scanId,
  });

  final Uint8List photo;
  final String? cell;
  final String? source;
  final String? scanId;
}

class AddDogPrefillNotifier extends Notifier<AddDogPrefill?> {
  String? _uid;
  AddDogPrefill? _value;

  /// Belongs to the person who scanned: gone when they sign out, and never
  /// the next person's.
  @override
  AddDogPrefill? build() {
    final (loading, uid) = ref.watch(
        authControllerProvider.select((a) => (a.isLoading, a.value?.uid)));
    // While signing in or out nobody has left yet.
    if (!loading) {
      if (_uid != null && uid != _uid) _value = null;
      _uid = uid;
    }
    return _value;
  }

  void set(AddDogPrefill? value) => state = _value = value;
}

final addDogPrefillProvider =
    NotifierProvider<AddDogPrefillNotifier, AddDogPrefill?>(
        AddDogPrefillNotifier.new);

/// Add dog's tab reset (round 5): back to the first step, empty, with a new
/// draft id. The same reset [RegisterController] does after a register.
void resetAddDog(WidgetRef ref) {
  ref.read(addDogPrefillProvider.notifier).set(null);
  ref.invalidate(registerWizardProvider);
}
