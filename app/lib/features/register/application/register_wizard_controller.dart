import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/location/geohash.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/breeds/breed_labels.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin.dart';

/// F003-T6: the duplicate-guard hook point. Inert until M3, when F-011 wires
/// the real `/v1/analyze` call behind it — the wizard already has the call
/// point (first body photo added) and the UI slot (photos step banner).
const bool kDuplicateGuardEnabled = false;

/// The wizard's steps, in order (S-07a–d).
enum WizardStep { photos, details, confirm }

/// Everything the wizard holds before confirm. Immutable; lives only in memory
/// — abandoning the wizard (back out, kill the app) discards it and leaves
/// zero public artifacts (F-003 AC2), because nothing is written until the
/// confirm step's single atomic batch.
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
    this.breedLabel,
    this.breedSuggestion,
    this.breedSuggestionLoading = false,
    this.breedChosenByUser = false,
    this.kind,
    this.showOnMap,
    this.draftId = '',
  });

  final WizardStep step;

  /// The id this dog will be saved under ([newDogId]), fixed for the life of
  /// the draft so registering it twice can only ever write one dog.
  final String draftId;
  final List<Uint8List> bodyPhotos;

  final String name;
  final String sex;
  final String ageBand;
  final String earNotch;
  final String collar;
  final List<String> temperamentTags;
  final String notes;
  final String areaLabel;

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
        WizardStep.details => nameValid && notesValid && kind != null,
        WizardStep.confirm => true,
      };

  bool get nameValid {
    final trimmed = name.trim();
    return trimmed.isNotEmpty && trimmed.length <= 40;
  }

  bool get notesValid => notes.trim().length <= 280;

  /// The draft to register. [pinCell] is the map cell, found at submit time;
  /// its first five characters are also the dog's ~5 km area, so one fix
  /// serves both.
  DogDraft toDraft({String? pinCell}) => DogDraft(
        details: DogDetails(
          name: name.trim(),
          sex: sex,
          ageBand: ageBand,
          earNotch: earNotch,
          collar: collar,
          temperamentTags: temperamentTags,
          notes: notes.trim().isEmpty ? null : notes.trim(),
          areaLabel: areaLabel.trim().isEmpty ? null : areaLabel.trim(),
          // Only a label this build recognises is persisted — the write path
          // must never be the thing that puts an unjoinable breed on a dog.
          breedLabel: isKnownBreedLabel(breedLabel) ? breedLabel : null,
          kind: kind,
        ),
        bodyPhotos: bodyPhotos,
        pinCell: onMap ? pinCell : null,
        geohash: pinCell?.substring(0, kGeohashPrecision),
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
    String? breedLabel,
    BreedSuggestion? breedSuggestion,
    bool? breedSuggestionLoading,
    bool? breedChosenByUser,
    DogKind? kind,
    bool? showOnMap,
    bool resetShowOnMap = false,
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
        breedLabel: breedLabel ?? this.breedLabel,
        breedSuggestion: breedSuggestion ?? this.breedSuggestion,
        breedSuggestionLoading:
            breedSuggestionLoading ?? this.breedSuggestionLoading,
        breedChosenByUser: breedChosenByUser ?? this.breedChosenByUser,
        kind: kind ?? this.kind,
        showOnMap: resetShowOnMap ? null : (showOnMap ?? this.showOnMap),
        draftId: draftId,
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
  WizardState build() => WizardState(draftId: newDogId());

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
    state = state.copyWith(bodyPhotos: [...state.bodyPhotos, bytes]);
    if (kDuplicateGuardEnabled && state.bodyPhotos.length == 1) {
      // F003-T6 call point: M3 posts the first photo to /v1/analyze here and
      // surfaces "this dog might already be registered" in the photos step.
    }
  }

  void removeBodyPhoto(int index) {
    final photos = [...state.bodyPhotos]..removeAt(index);
    state = state.copyWith(bodyPhotos: photos);
  }

  void setName(String v) => state = state.copyWith(name: v);
  void setSex(String v) => state = state.copyWith(sex: v);
  void setAgeBand(String v) => state = state.copyWith(ageBand: v);
  void setEarNotch(String v) => state = state.copyWith(earNotch: v);
  void setCollar(String v) => state = state.copyWith(collar: v);
  void setNotes(String v) => state = state.copyWith(notes: v);
  void setAreaLabel(String v) => state = state.copyWith(areaLabel: v);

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
