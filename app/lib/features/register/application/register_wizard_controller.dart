import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/dogs/dog_repository.dart';

/// F003-T6: the duplicate-guard hook point. Inert until M3, when F-011 wires
/// the real `/v1/analyze` call behind it — the wizard already has the call
/// point (first body photo added) and the UI slot (photos step banner).
const bool kDuplicateGuardEnabled = false;

/// The wizard's steps, in order (S-07a–d).
enum WizardStep { photos, nose, details, confirm }

/// Everything the wizard holds before confirm. Immutable; lives only in memory
/// — abandoning the wizard (back out, kill the app) discards it and leaves
/// zero public artifacts (F-003 AC2), because nothing is written until the
/// confirm step's single atomic batch.
class WizardState {
  const WizardState({
    this.step = WizardStep.photos,
    this.bodyPhotos = const [],
    this.nosePhotos = const [],
    this.noseSkipped = false,
    this.name = '',
    this.sex = 'unknown',
    this.ageBand = 'adult',
    this.earNotch = 'unsure',
    this.collar = 'unsure',
    this.temperamentTags = const [],
    this.notes = '',
    this.areaLabel = '',
  });

  final WizardStep step;
  final List<Uint8List> bodyPhotos;
  final List<Uint8List> nosePhotos;

  /// True when the person explicitly chose to skip the nose step (F-005 T4);
  /// distinct from "hasn't captured yet".
  final bool noseSkipped;

  final String name;
  final String sex;
  final String ageBand;
  final String earNotch;
  final String collar;
  final List<String> temperamentTags;
  final String notes;
  final String areaLabel;

  static const int maxBodyPhotos = 5;
  static const int maxNosePhotos = 3;

  /// Gate for the Next button, per step. Kept here (not in the widget) so the
  /// state machine is unit-testable without pumping a single widget.
  bool get canProceed => switch (step) {
        // At least one photo: a profile the scanner can't recognize anyone
        // from isn't an identity. 2–5 recommended in UI copy.
        WizardStep.photos => bodyPhotos.isNotEmpty,
        // Leaving the nose step requires a decision: shots or an explicit skip.
        WizardStep.nose => nosePhotos.isNotEmpty || noseSkipped,
        WizardStep.details => nameValid && notesValid,
        WizardStep.confirm => true,
      };

  bool get nameValid {
    final trimmed = name.trim();
    return trimmed.isNotEmpty && trimmed.length <= 40;
  }

  bool get notesValid => notes.trim().length <= 280;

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
        ),
        bodyPhotos: bodyPhotos,
        // An explicit skip discards nothing — there is nothing to discard; the
        // draft's nosePrintStatus derives from the list being empty.
        nosePhotos: nosePhotos,
      );

  WizardState copyWith({
    WizardStep? step,
    List<Uint8List>? bodyPhotos,
    List<Uint8List>? nosePhotos,
    bool? noseSkipped,
    String? name,
    String? sex,
    String? ageBand,
    String? earNotch,
    String? collar,
    List<String>? temperamentTags,
    String? notes,
    String? areaLabel,
  }) =>
      WizardState(
        step: step ?? this.step,
        bodyPhotos: bodyPhotos ?? this.bodyPhotos,
        nosePhotos: nosePhotos ?? this.nosePhotos,
        noseSkipped: noseSkipped ?? this.noseSkipped,
        name: name ?? this.name,
        sex: sex ?? this.sex,
        ageBand: ageBand ?? this.ageBand,
        earNotch: earNotch ?? this.earNotch,
        collar: collar ?? this.collar,
        temperamentTags: temperamentTags ?? this.temperamentTags,
        notes: notes ?? this.notes,
        areaLabel: areaLabel ?? this.areaLabel,
      );
}

/// The wizard state machine (F003-T1). autoDispose = leaving the wizard route
/// discards the draft — abandonment is the *default*, publishing is the
/// exception that takes an explicit confirm.
class RegisterWizardController extends Notifier<WizardState> {
  @override
  WizardState build() => const WizardState();

  void next() {
    if (!state.canProceed) return;
    final steps = WizardStep.values;
    final i = steps.indexOf(state.step);
    if (i < steps.length - 1) state = state.copyWith(step: steps[i + 1]);
  }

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

  void addNosePhoto(Uint8List bytes) {
    if (state.nosePhotos.length >= WizardState.maxNosePhotos) return;
    state = state.copyWith(
      nosePhotos: [...state.nosePhotos, bytes],
      noseSkipped: false,
    );
  }

  void removeNosePhoto(int index) {
    final photos = [...state.nosePhotos]..removeAt(index);
    state = state.copyWith(nosePhotos: photos);
  }

  void skipNose() =>
      state = state.copyWith(noseSkipped: true, nosePhotos: const []);

  void setName(String v) => state = state.copyWith(name: v);
  void setSex(String v) => state = state.copyWith(sex: v);
  void setAgeBand(String v) => state = state.copyWith(ageBand: v);
  void setEarNotch(String v) => state = state.copyWith(earNotch: v);
  void setCollar(String v) => state = state.copyWith(collar: v);
  void setNotes(String v) => state = state.copyWith(notes: v);
  void setAreaLabel(String v) => state = state.copyWith(areaLabel: v);

  void toggleTemperamentTag(String tag) {
    final tags = [...state.temperamentTags];
    tags.contains(tag) ? tags.remove(tag) : tags.add(tag);
    state = state.copyWith(temperamentTags: tags);
  }
}

final registerWizardProvider =
    NotifierProvider.autoDispose<RegisterWizardController, WizardState>(
        RegisterWizardController.new);
