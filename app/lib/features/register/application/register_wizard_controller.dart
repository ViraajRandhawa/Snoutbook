import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/camera/camera_shot.dart';
import '../../../core/images/dog_vision.dart';
import '../../../core/images/key_frame.dart';
import '../../../core/images/lost_photo.dart';
import '../../../core/location/geohash.dart';
import '../../../core/location/location_service.dart';
import '../../../core/location/place_trust.dart';
import '../../../data/ai_client/ai_client.dart';
import '../../../data/breeds/breed_labels.dart';
import '../../../data/dogs/dog.dart' show HomeSource;
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin.dart';
import '../../auth/application/auth_controller.dart';
import '../../map/data/place_namer.dart';
import 'photo_upload_queue.dart';
import '../../../core/format/text_limits.dart';

/// F003-T6: the duplicate-guard hook point. Inert until M3, when F-011 wires
/// the real `/v1/analyze` call behind it.
const bool kDuplicateGuardEnabled = false;

/// Everything Add dog holds before Add (round 8: album or camera, then one
/// Details form). Immutable; lives only in memory. Abandoning it (Cancel,
/// swipe down, kill the app) discards it and leaves zero public artifacts
/// (F-003 AC2). Its photos are sent early, as drafts no one else can read
/// (ADR-0045); they become the dog's only in Add's single atomic batch.
class WizardState {
  const WizardState({
    this.shots = const [],
    this.name = '',
    this.sex = 'unknown',
    this.ageBand = 'adult',
    this.earNotch = 'unsure',
    this.collar = 'unsure',
    this.temperamentTags = const [],
    this.notes = '',
    this.areaLabel = '',
    this.city = '',
    this.found,
    this.wordsByHand = false,
    this.place,
    this.question,
    this.questionName,
    this.evidence,
    this.placeTouched = false,
    this.locating = false,
    this.breedLabel,
    this.breedSuggestion,
    this.breedSuggestionLoading = false,
    this.breedChosenByUser = false,
    this.kind = DogKind.street,
    this.showOnMap,
    this.draftId = '',
    this.photoChecks = const [],
    this.frames = const [],
  });

  /// The id this dog will be saved under ([newDogId]), fixed for the life of
  /// the draft so adding it twice can only ever write one dog.
  final String draftId;

  /// The photos in display order. `shots[0]` is the KEY photo, the one people
  /// see first (the camera's and album's convention, [makeKey]). Each keeps
  /// what it knew about place and time, on the phone only.
  final List<CameraShot> shots;

  List<Uint8List> get bodyPhotos => [for (final s in shots) s.bytes];

  /// What each shot says about where the dog is ([judgePlace]).
  List<PhotoClue> get clues => [
        for (final s in shots)
          PhotoClue(
            fromCamera: s.source == ShotSource.camera,
            takenAt: s.takenAt,
            gps: s.photoPlace == null
                ? null
                : (lat: s.photoPlace!.lat, lon: s.photoPlace!.lon),
          ),
      ];

  /// The phone's own look at each shot (ADR-0025), same order; null while it
  /// is still looking.
  final List<DogCheck?> photoChecks;

  /// The frame the person set on each shot, same order; null where they
  /// haven't framed it.
  final List<KeyFrame?> frames;

  DogCheck? checkOf(int i) => i < photoChecks.length ? photoChecks[i] : null;

  /// The frame the person set on photo [i]; null until they do.
  KeyFrame? setFrameOf(int i) => i < frames.length ? frames[i] : null;

  /// Photo [i]'s frame: the person's, or else [defaultFrameOf].
  KeyFrame? frameOf(int i) => setFrameOf(i) ?? defaultFrameOf(i);

  /// The largest frame of photo [i]'s orientation centred on the dog's face
  /// (or the middle when the phone found none). What "Reset" goes back to.
  KeyFrame? defaultFrameOf(int i) {
    if (i < 0 || i >= shots.length) return null;
    final size = jpegSize(shots[i].bytes);
    if (size == null) return null;
    final face = checkOf(i)?.face;
    return KeyFrame.around(size.width, size.height,
        focusX: face?.x ?? 0.5, focusY: face?.y ?? 0.5);
  }

  /// The key photo's frame.
  KeyFrame? get effectiveKeyFrame => frameOf(0);

  final String name;
  final String sex;
  final String ageBand;
  final String earNotch;
  final String collar;
  final List<String> temperamentTags;
  final String notes;

  /// [place]'s name, as the location row shows it.
  final String areaLabel;
  final String city;

  /// What the phone calls [place], while [areaLabel] comes from there; null
  /// for words a person wrote.
  final PlaceName? found;

  /// The person wrote [areaLabel].
  final bool wordsByHand;

  /// Where the dog lives and where that came from (ADR-0047). While a
  /// conflict is open this is the side kept unless the person picks
  /// [question].
  final PlaceCandidate? place;

  /// An open conflict's other place, asked about under the location row.
  final PlaceCandidate? question;

  /// [question]'s name, for the question and its button.
  final PlaceName? questionName;

  /// The side the person did not pick when they answered a conflict, kept
  /// as the dog's `placeEvidence` (its ~5 km cell only).
  final PlaceCandidate? evidence;

  /// The person set the place themselves (the map sheet or the conflict's
  /// answer): new photos no longer move it.
  final bool placeTouched;

  /// Still asking the phone where it is.
  final bool locating;

  /// The words may say where exactly the dog is.
  bool get namesTheSpot => kind != DogKind.pet && onMap;

  /// The source shown in the trust chip and stored: [PlaceSource.conflict]
  /// while [question] is open.
  PlaceSource? get placeSource =>
      place == null ? null : (question != null ? PlaceSource.conflict : place!.source);

  /// [place] as a geohash-8 cell: the map pin, and its first five
  /// characters the ~5 km area.
  String? get homeCell => place == null
      ? null
      : encodeGeohash(place!.point.lat, place!.point.lon,
          precision: kPinPrecision);

  /// The breed the person is going with: a slug from [kBreedDisplayNames], or
  /// null while nothing has been chosen or suggested. [breedSuggestion] only
  /// ever *proposes* a value into it.
  final String? breedLabel;

  /// The AI's read of the photos, kept alongside the chosen label so the form
  /// can mark the field `GUESS`. Null means no suggestion, never "no breed".
  final BreedSuggestion? breedSuggestion;
  final bool breedSuggestionLoading;

  /// True once the person has picked a breed themselves: a label they chose
  /// survives a later suggestion; one that merely arrived is replaced.
  final bool breedChosenByUser;

  /// Street dog or pet (ADR-0023). Street dog unless the person says pet
  /// (round 8, Vortex's pick).
  final DogKind? kind;

  /// The person's own answer to "Show on map"; null until they touch it,
  /// when the kind's default applies.
  final bool? showOnMap;

  /// Whether the dog goes on the map when added.
  bool get onMap => kind != null && (showOnMap ?? kind!.onMapByDefault);

  static const int maxBodyPhotos = kMaxDogPhotos;

  /// Add lights up with two photos, a name, a kind and a place (spec §3.4).
  bool get canAdd =>
      shots.length >= kMinDogPhotos &&
      nameValid &&
      notesValid &&
      kind != null &&
      place != null;

  bool get nameValid {
    final trimmed = name.trim();
    return trimmed.isNotEmpty && runeLength(trimmed) <= kMaxNameLength;
  }

  bool get notesValid => runeLength(notes.trim()) <= kMaxNotesLength;

  /// The draft to register. The place is the map pin (if the dog goes on
  /// the map), and its first five characters the dog's ~5 km area.
  DogDraft toDraft() {
    final cell = homeCell;
    final other = question ?? evidence;
    return DogDraft(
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
        // Only a label this build recognises is persisted: the write path
        // must never be the thing that puts an unjoinable breed on a dog.
        breedLabel: isKnownBreedLabel(breedLabel) ? breedLabel : null,
        kind: kind,
      ),
      // The key photo is first: it commits with the dog (registerDog).
      bodyPhotos: bodyPhotos,
      keyFrame: effectiveKeyFrame,
      photoFrames: [for (var i = 0; i < shots.length; i++) frameOf(i)],
      pinCell: onMap && cell != null ? cell.substring(0, kind!.pinPrecision) : null,
      geohash: cell?.substring(0, kGeohashPrecision),
      placeSource: placeSource,
      placeEvidence: cell == null || other == null ? null : PlaceEvidence.of(other),
      dogId: draftId.isEmpty ? null : draftId,
    );
  }

  WizardState copyWith({
    List<CameraShot>? shots,
    String? name,
    String? sex,
    String? ageBand,
    String? earNotch,
    String? collar,
    List<String>? temperamentTags,
    String? notes,
    String? areaLabel,
    String? city,
    PlaceName? found,
    bool wordsByHand = false,
    bool resetPlace = false,
    PlaceCandidate? place,
    PlaceCandidate? question,
    PlaceName? questionName,
    PlaceCandidate? evidence,
    bool? placeTouched,
    bool? locating,
    String? breedLabel,
    BreedSuggestion? breedSuggestion,
    bool? breedSuggestionLoading,
    bool? breedChosenByUser,
    DogKind? kind,
    bool? showOnMap,
    bool resetShowOnMap = false,
    List<DogCheck?>? photoChecks,
    List<KeyFrame?>? frames,
  }) =>
      WizardState(
        shots: shots ?? this.shots,
        name: name ?? this.name,
        sex: sex ?? this.sex,
        ageBand: ageBand ?? this.ageBand,
        earNotch: earNotch ?? this.earNotch,
        collar: collar ?? this.collar,
        temperamentTags: temperamentTags ?? this.temperamentTags,
        notes: notes ?? this.notes,
        areaLabel: areaLabel ?? this.areaLabel,
        city: city ?? this.city,
        // A new place replaces place, question and both names together.
        found: resetPlace ? found : (found ?? this.found),
        wordsByHand: resetPlace ? wordsByHand : this.wordsByHand,
        place: resetPlace ? place : (place ?? this.place),
        question: resetPlace ? question : (question ?? this.question),
        questionName:
            resetPlace ? questionName : (questionName ?? this.questionName),
        evidence: resetPlace ? evidence : (evidence ?? this.evidence),
        placeTouched: placeTouched ?? this.placeTouched,
        locating: locating ?? this.locating,
        breedLabel: breedLabel ?? this.breedLabel,
        breedSuggestion: breedSuggestion ?? this.breedSuggestion,
        breedSuggestionLoading:
            breedSuggestionLoading ?? this.breedSuggestionLoading,
        breedChosenByUser: breedChosenByUser ?? this.breedChosenByUser,
        kind: kind ?? this.kind,
        showOnMap: resetShowOnMap ? null : (showOnMap ?? this.showOnMap),
        draftId: draftId,
        photoChecks: photoChecks ?? this.photoChecks,
        frames: frames ?? this.frames,
      );
}

/// The Add dog state machine. autoDispose: closing Add dog discards the
/// draft; abandonment is the *default*, publishing the exception that takes
/// an explicit Add. [RegisterController] also resets it after an Add.
class RegisterWizardController extends Notifier<WizardState> {
  /// What the phone said about where it is, once asked.
  PhoneClue? _phone;
  bool _asked = false;

  /// A scan's place carried over (spec §3.2: "here now" from the scan).
  PlaceCandidate? _seed;

  @override
  WizardState build() {
    _phone = null;
    _asked = false;
    _detailsOpen = false;
    _seed = null;
    // A photo Android took away by stopping the app comes back here, whether
    // it arrives before or after Add dog opens.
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
    // the draft without adding it (Cancel, a new prefill, sign-out) deletes
    // them; an Add tells the queue first, so this is a no-op then.
    final uploads = ref.read(photoUploadQueueProvider);
    final draftId = newDogId();
    ref.onDispose(() => unawaited(uploads.discardDraft(draftId)));
    if (prefill == null) return WizardState(draftId: draftId);

    final takenAt = prefill.takenAt;
    final shot = CameraShot(
        bytes: prefill.photo,
        source: takenAt == null ? ShotSource.library : ShotSource.camera,
        takenAt: takenAt);
    final cell = prefill.cell;
    if (cell != null) {
      final c = decodeGeohash(cell);
      _seed = PlaceCandidate((lat: c.centreLatitude, lon: c.centreLongitude),
          prefillSource(prefill.source));
    }
    Future.microtask(() {
      if (!ref.mounted) return;
      _upload(shot.bytes);
      unawaited(_check(shot.bytes));
      if (_seed != null) unawaited(_name());
    });
    return WizardState(
      draftId: draftId,
      shots: [shot],
      photoChecks: const [null],
      frames: const [null],
      place: _seed,
    );
  }

  // --- Photos ---------------------------------------------------------------

  /// The album's or camera's list, in display order (`[0]` = KEY). New shots
  /// start uploading and being checked; shots no longer there are taken back
  /// from the upload queue. What each shot was told (check, frame) moves with
  /// it.
  void setShots(List<CameraShot> shots) {
    final old = state.shots;
    final kept = shots.take(WizardState.maxBodyPhotos).toList();
    int oldIndex(CameraShot s) =>
        old.indexWhere((o) => identical(o.bytes, s.bytes));
    final checks = <DogCheck?>[];
    final frames = <KeyFrame?>[];
    final fresh = <CameraShot>[];
    for (final s in kept) {
      final i = oldIndex(s);
      checks.add(i < 0 ? null : state.checkOf(i));
      frames.add(i < 0 ? null : state.setFrameOf(i));
      if (i < 0) fresh.add(s);
    }
    final queue = ref.read(photoUploadQueueProvider);
    for (final o in old) {
      if (!kept.any((s) => identical(s.bytes, o.bytes))) {
        queue.remove(state.draftId, o.bytes);
      }
    }
    state = state.copyWith(shots: kept, photoChecks: checks, frames: frames);
    for (final s in fresh) {
      _upload(s.bytes);
      unawaited(_check(s.bytes));
    }
    _judge();
    if (fresh.isNotEmpty && _detailsOpen) unawaited(suggestBreed(again: true));
  }

  /// Adds one photo the phone has no place or time for (a lost Android
  /// photo; tests).
  void addBodyPhoto(Uint8List bytes) {
    if (state.shots.length >= WizardState.maxBodyPhotos) return;
    setShots([
      ...state.shots,
      CameraShot(bytes: bytes, source: ShotSource.library),
    ]);
  }

  void removeBodyPhoto(int index) {
    if (index < 0 || index >= state.shots.length) return;
    setShots([...state.shots]..removeAt(index));
  }

  /// "Make key": photo [index] moves to the front. Every frame stays.
  void setKeyPhoto(int index) {
    if (index <= 0 || index >= state.shots.length) return;
    setShots(makeKey(state.shots, index));
  }

  /// Frames photo [index].
  void setFrame(int index, KeyFrame frame) {
    if (index < 0 || index >= state.shots.length) return;
    final frames =
        List<KeyFrame?>.generate(state.shots.length, state.setFrameOf);
    frames[index] = frame;
    state = state.copyWith(frames: frames);
  }

  /// Asks the phone whether [bytes] shows a dog (never throws, ~0.5 s), and
  /// files the answer against that photo wherever it has moved to since.
  Future<void> _check(Uint8List bytes) async {
    final check = await ref.read(dogVisionProvider).check(bytes);
    if (!ref.mounted) return;
    final i = state.shots.indexWhere((s) => identical(s.bytes, bytes));
    if (i < 0) return;
    final checks =
        List<DogCheck?>.generate(state.shots.length, state.checkOf);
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

  // --- The Details form ------------------------------------------------------

  bool _detailsOpen = false;

  /// The Details form is on screen: ask the phone where it is (once) and
  /// what the photos look like.
  void openDetails() {
    _detailsOpen = true;
    unawaited(locate());
    unawaited(suggestBreed());
  }

  /// Asks the location service once; a fix taken now, within two minutes of
  /// a camera shot, is "here now" (ADR-0047). Null is normal: no permission,
  /// no fix, or a scan already said where.
  Future<void> locate() async {
    if (_asked || _seed != null) return;
    _asked = true;
    state = state.copyWith(locating: true);
    final fix = await ref.read(locationServiceProvider).currentPlace();
    if (!ref.mounted) return;
    if (fix != null && fix.isExact) {
      _phone = PhoneClue(
          point: (lat: fix.lat, lon: fix.lon),
          accuracyMetres: fix.accuracyMetres,
          at: DateTime.now());
    }
    state = state.copyWith(locating: false);
    _judge();
  }

  /// Weighs the photos and the phone again, unless the person already set
  /// the place, and names what it found.
  void _judge() {
    if (state.placeTouched) return;
    final seed = _seed;
    final j = seed != null
        ? judgeHeld(seed, photos: state.clues)
        : judgePlace(photos: state.clues, phone: _phone);
    if (j.place == state.place && j.question == state.question) return;
    state = state.copyWith(
      resetPlace: true,
      place: j.place,
      question: j.question,
      areaLabel: j.place == state.place ? state.areaLabel : '',
      city: j.place == state.place ? state.city : '',
      found: j.place == state.place ? state.found : null,
      wordsByHand: j.place == state.place && state.wordsByHand,
    );
    unawaited(_name());
  }

  /// Names [WizardState.place] and the question on the phone's geocoder,
  /// and files the names if the place hasn't moved since.
  Future<void> _name() async {
    final namer = ref.read(placeNamerProvider);
    final place = state.place, question = state.question;
    final names = await Future.wait<PlaceName?>([
      if (place != null && state.areaLabel.isEmpty)
        namer.nameOf(place.point.lat, place.point.lon)
      else
        Future.value(null),
      if (question != null)
        namer.nameOf(question.point.lat, question.point.lon)
      else
        Future.value(null),
    ]);
    if (!ref.mounted) return;
    if (state.place == place && names[0] != null) {
      final words = names[0]!.words(exact: state.namesTheSpot);
      state = state.copyWith(
          areaLabel: words.area, city: words.city, found: names[0]);
    }
    if (question != null && state.question == question && names[1] != null) {
      state = state.copyWith(questionName: names[1]);
    }
  }

  /// The map sheet's Done: the place the person chose there. A typed place
  /// is still held against the photos (Tim's case); a pin they moved, or
  /// their own position, is theirs.
  void setPlace({
    required String areaLabel,
    required String city,
    required String cell,
    required PlaceSource source,
    PlaceName? found,
    bool wordsByHand = false,
  }) {
    final c = decodeGeohash(cell);
    final picked = PlaceCandidate(
        (lat: c.centreLatitude, lon: c.centreLongitude), source);
    final j = source == PlaceSource.typed
        ? judgeHeld(picked, photos: state.clues)
        : judgeHeld(picked, photos: const []);
    state = state.copyWith(
      resetPlace: true,
      place: j.place,
      question: j.question,
      areaLabel: areaLabel,
      city: city,
      found: found,
      wordsByHand: wordsByHand,
      placeTouched: true,
    );
    if (j.question != null) unawaited(_name());
  }

  /// The conflict's answer: [pickQuestion] true takes the place asked about
  /// ("Havelock Island"), false keeps the one shown. The other is kept as
  /// evidence ([PlaceEvidence]).
  void answerConflict({required bool pickQuestion}) {
    final place = state.place, question = state.question;
    if (place == null || question == null) return;
    final picked = pickQuestion ? question : place;
    final other = pickQuestion ? place : question;
    final name = state.questionName;
    final words = name?.words(exact: state.namesTheSpot);
    state = state.copyWith(
      resetPlace: true,
      place: PlaceCandidate(picked.point, answeredSource(picked)),
      evidence: other,
      areaLabel: pickQuestion ? (words?.area ?? '') : state.areaLabel,
      city: pickQuestion ? (words?.city ?? '') : state.city,
      found: pickQuestion ? name : state.found,
      wordsByHand: !pickQuestion && state.wordsByHand,
      placeTouched: true,
    );
    if (pickQuestion && name == null) unawaited(_name());
  }

  // --- Fields ------------------------------------------------------------------

  /// Asks the AI service what the photos look like and pre-fills the breed
  /// field (`GUESS`). Never surfaces a failure: a null suggestion leaves the
  /// field for the person. [again]: photos changed, ask once more unless the
  /// person chose a breed.
  Future<void> suggestBreed({bool again = false}) async {
    final photos = state.bodyPhotos;
    if (photos.isEmpty || state.breedSuggestionLoading) return;
    if (again && state.breedChosenByUser) return;
    if (!again && state.breedSuggestion != null) return;

    state = state.copyWith(breedSuggestionLoading: true);
    final suggestion = await ref.read(aiClientProvider).suggestBreed(photos);
    // Closing Add dog mid-request disposes this notifier.
    if (!ref.mounted) return;

    state = state.copyWith(
      // A breed the person picked themselves is never overwritten.
      breedLabel: state.breedChosenByUser
          ? state.breedLabel
          : (suggestion?.label ?? state.breedLabel),
      breedSuggestion: suggestion,
      breedSuggestionLoading: false,
    );
  }

  void setBreedLabel(String label) =>
      state = state.copyWith(breedLabel: label, breedChosenByUser: true);

  void setName(String v) => state = state.copyWith(name: v);
  void setSex(String v) => state = state.copyWith(sex: v);
  void setAgeBand(String v) => state = state.copyWith(ageBand: v);
  void setEarNotch(String v) => state = state.copyWith(earNotch: v);
  void setCollar(String v) => state = state.copyWith(collar: v);
  void setNotes(String v) => state = state.copyWith(notes: v);

  /// A new kind brings back that kind's map default: a pet never inherits a
  /// "show" that was meant for a street dog.
  void setKind(DogKind v) {
    if (v == state.kind) return;
    _reword(state.copyWith(kind: v, resetShowOnMap: true));
  }

  void setShowOnMap(bool v) => _reword(state.copyWith(showOnMap: v));

  /// Takes on [next], whose words may name the spot while the ones before
  /// didn't, or the other way round. Words a person wrote stay.
  void _reword(WizardState next) {
    final before = state.found?.words(exact: state.namesTheSpot);
    final after = state.found?.words(exact: next.namesTheSpot);
    state = before == null || after == null || state.areaLabel != before.area
        ? next
        : next.copyWith(areaLabel: after.area, city: after.city);
  }

  void toggleTemperamentTag(String tag) {
    final tags = [...state.temperamentTags];
    tags.contains(tag) ? tags.remove(tag) : tags.add(tag);
    state = state.copyWith(temperamentTags: tags);
  }
}

final registerWizardProvider =
    NotifierProvider.autoDispose<RegisterWizardController, WizardState>(
        RegisterWizardController.new);

/// The trust a scan's place carries into Add dog: the phone's fix at the
/// scan is "here now"; a spot from a photo or put on the map is a place the
/// person gave.
PlaceSource prefillSource(String? homeSource) => switch (homeSource) {
      HomeSource.here => PlaceSource.here,
      HomeSource.area => PlaceSource.typed,
      _ => PlaceSource.pinned,
    };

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
    this.takenAt,
  });

  final Uint8List photo;

  /// When Snoutbook's camera took [photo]. Null for one from the library:
  /// where the phone is now says nothing about that dog (ADR-0029).
  final DateTime? takenAt;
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
