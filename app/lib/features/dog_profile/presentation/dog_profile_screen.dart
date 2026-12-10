import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/camera/camera_shot.dart' show kMaxDogPhotos, kMinDogPhotos;
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/images/dog_vision.dart';
import '../../../core/images/image_pipeline.dart';
import '../../../core/images/key_frame.dart';
import '../../../core/format/dog_id.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/motion/springs.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/breed_field.dart';
import '../../../core/widgets/decode_width.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../core/widgets/choice_field.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../core/widgets/key_photo_framer.dart';
import '../../../core/widgets/notebook/notebook_message.dart';
import '../../../core/widgets/notebook/notebook_objects.dart';
import '../../../data/ai_client/ai_client.dart' show PhotoKeptException, PhotoKeptReason, PhotoNotAllowedException;
import '../../../data/auth/app_user.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/users/user_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../comments/application/comments_controller.dart';
import '../../comments/presentation/dog_comments_section.dart';
import '../../confirmations/presentation/sightings_review.dart'
    show LearnedPhotosSection;
import '../../comments/presentation/report_sheet.dart';
import '../../../data/map/map_pin_repository.dart' show dogPinProvider;
import '../../map/presentation/dog_map_row.dart';
import '../../map/presentation/location_picker.dart';
import '../../map/presentation/map_share.dart';
import '../application/identity_line.dart';
import '../application/swipe_hint.dart';
import 'breed_knowledge_block.dart';
import 'photo_pages.dart';
import 'remove_dog.dart';
import '../../../core/env/backend.dart';
import '../../../core/widgets/busy.dart';

/// Loads a single dog by id. Invalidated after registrant edits so the profile
/// re-renders what was actually persisted (F-006 AC4).
final dogByIdProvider = FutureProvider.family<Dog?, String>(
  (ref, id) => ref.watch(dogRepositoryProvider).getDog(id),
);

/// The dog for its page: until the read answers, the copy the lists already
/// hold, so the page opens at once. The read's answer wins, "gone" included.
AsyncValue<Dog?> watchDogForPage(WidgetRef ref, String id) {
  final read = ref.watch(dogByIdProvider(id));
  if (!read.isLoading || read.hasValue || !ref.exists(dogsProvider)) {
    return read;
  }
  for (final dog in ref.read(dogsProvider).value ?? const <Dog>[]) {
    if (dog.id == id) return AsyncData<Dog?>(dog);
  }
  return read;
}

/// "Registered by …" attribution. Null resolves to a fallback in the UI;
/// signed-out readers can't read `users/` (rules) and simply get the fallback.
final registrantNameProvider = FutureProvider.family<String?, String>(
  (ref, uid) =>
      uid.isEmpty ? Future.value(null) : ref.watch(userRepositoryProvider).displayNameOf(uid),
);

/// DOG PROFILE (S-08, F-006). The "Meet" in See → Scan → Meet: everything
/// registration captured, presented as someone worth meeting — plus the
/// registrant's editing surface, invisible to everyone else.
///
/// No "Dog profile" title (round 8, G7): the dog's name under the photo is
/// the page's large title, and it moves into the bar once it scrolls under it.
class DogProfileScreen extends ConsumerStatefulWidget {
  const DogProfileScreen({super.key, required this.dogId});

  final String dogId;

  @override
  ConsumerState<DogProfileScreen> createState() => _DogProfileScreenState();
}

class _DogProfileScreenState extends ConsumerState<DogProfileScreen> {
  final _scroll = ScrollController();
  final _nameKey = GlobalKey();

  /// Whether the name in the page has gone under the bar.
  final _nameUnderBar = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_check);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _nameUnderBar.dispose();
    super.dispose();
  }

  bool _checkQueued = false;

  /// A scroll is heard before its frame is laid out, so the name is measured
  /// after the frame, once per frame.
  void _check() {
    if (_checkQueued) return;
    _checkQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkQueued = false;
      _measure();
    });
  }

  void _measure() {
    final box = _nameKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !mounted) return;
    final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
    final bar = MediaQuery.paddingOf(context).top + kToolbarHeight;
    _nameUnderBar.value = bottom <= bar;
  }

  @override
  Widget build(BuildContext context) {
    final dog = watchDogForPage(ref, widget.dogId);
    final name = dog.value?.name;

    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: ValueListenableBuilder<bool>(
          valueListenable: _nameUnderBar,
          builder: (context, under, _) => AnimatedSwitcher(
            duration: AppMotion.durationOf(context, AppSprings.quick),
            child: under && name != null
                ? Text(
                    name,
                    key: const Key('dog-bar-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontSize: 20),
                  )
                : const SizedBox.shrink(),
          ),
        ),
        actions: [
          if (dog.value case final d?) ...[
            OwnerDogMenu(dog: d, leaveOnRemove: true),
            ReportDogMenu(dog: d),
          ],
        ],
      ),
      body: DogProfileBody(
        dogId: widget.dogId,
        scrollController: _scroll,
        nameKey: _nameKey,
      ),
    );
  }
}

/// The profile under the app bar: the screen's body, and the map's bottom
/// sheet (Snoutbook 6), which hands in its drag [scrollController] so the
/// sheet moves with the scroll.
class DogProfileBody extends ConsumerWidget {
  const DogProfileBody({
    super.key,
    required this.dogId,
    this.scrollController,
    this.nameKey,
  });

  final String dogId;
  final ScrollController? scrollController;

  /// On the dog's name, so the screen can tell when it scrolls under the bar.
  final Key? nameKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dog = watchDogForPage(ref, dogId);
    // Every state scrolls, so a sheet can always be dragged.
    Widget scroll(Widget child) =>
        ListView(controller: scrollController, children: [child]);
    return dog.when(
      loading: () => scroll(const Padding(
        padding: EdgeInsets.all(AppSpace.l),
        child: Column(
          children: [
            SkeletonBlock(height: 260, radius: 2),
            SizedBox(height: AppSpace.l),
            SkeletonBlock(width: 180, height: 34),
            SizedBox(height: AppSpace.s),
            SkeletonBlock(width: 240, height: 16),
          ],
        ),
      )),
      error: (_, _) => scroll(const NotebookMessage(
        error: true,
        title: 'Sorry, we couldn’t load this dog right now.',
        subtitle: 'Check your connection and try again.',
      )),
      data: (d) => d == null
          ? scroll(const NotebookMessage(
              title: 'We couldn’t find this dog.',
              subtitle: 'The link may be old, or the profile was archived.',
            ))
          : _Profile(
              dog: d, scrollController: scrollController, nameKey: nameKey),
    );
  }
}

class _Profile extends ConsumerWidget {
  const _Profile({required this.dog, this.scrollController, this.nameKey});

  final Dog dog;
  final ScrollController? scrollController;
  final Key? nameKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final AppUser? me = ref.watch(currentUserProvider);
    final isRegistrant =
        me != null && dog.registeredBy.isNotEmpty && me.uid == dog.registeredBy;

    final t = context.snout;
    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        // The taped photo is the profile's one object detail (DESIGN-notebook.md).
        _Gallery(dog: dog),
        const SizedBox(height: 12),
        EntryLine(parts: [
          'Entry',
          dogIdShort(dog.id),
          if (dog.createdAt != null) 'since ${_since(dog.createdAt!)}',
        ]),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(dog.name,
                            key: nameKey,
                            style: theme.textTheme.displaySmall),
                      ),
                      if (dog.isArchived) ...[
                        const SizedBox(width: 8),
                        Text('ARCHIVED',
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: t.inkMuted)),
                      ],
                    ],
                  ),
                  if (identityLine(dog).isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      identityLine(dog),
                      style: theme.textTheme.bodyLarge
                          ?.copyWith(color: t.inkMuted),
                    ),
                  ],
                ],
              ),
            ),
            if (isRegistrant)
              IconButton(
                tooltip: 'Edit details',
                icon: Icon(PhosphorIcons.pencilSimple(), color: t.ink),
                onPressed: () => showEditDogSheet(context, ref, dog),
              ),
          ],
        ),
        // Safety before delight (Principle 2): the caution banner outranks
        // every content element below the name (F006-T3 / AC2).
        if (dog.hasAvoidTag) ...[
          const SizedBox(height: AppSpace.m),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: Border.all(color: t.redPencil, width: 1),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(PhosphorIcons.warning(), color: t.redPencil, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'People have marked this dog as one to avoid. Please don’t '
                    'approach them or feed them by hand.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: t.ink,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (dog.temperamentTags.isNotEmpty) ...[
          const SizedBox(height: AppSpace.m),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final tag in dog.temperamentTags)
                Chip(
                  label: Text(_tagLabel(tag)),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ],
        const SizedBox(height: AppSpace.l),
        _Facts(dog: dog),
        if (isRegistrant && !dog.isArchived) ...[
          const SizedBox(height: AppSpace.l),
          DogMapRow(dog: dog),
        ],
        // The knowledge block sits *below* the avoid banner and the dog's own
        // temperament tags, and above the softer content. Both orderings are
        // deliberate: this dog's actual tags outrank breed generalisations
        // (editorial rule 5), and safety-shaped content outranks notes and
        // attribution (rule 1 / F-006 AC2).
        const SizedBox(height: AppSpace.l),
        BreedKnowledgeBlock(dog: dog),
        if (dog.notes != null && dog.notes!.isNotEmpty) ...[
          const SizedBox(height: AppSpace.l),
          Text('NOTES',
              style: theme.textTheme.labelSmall?.copyWith(color: t.inkMuted)),
          const SizedBox(height: 6),
          Text(dog.notes!,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.45)),
        ],
        if (isRegistrant) LearnedPhotosSection(dog: dog),
        const SizedBox(height: AppSpace.l),
        _Attribution(dog: dog),
        DogCommentsSection(dogId: dog.id, readOnly: dog.isArchived),
      ],
    );
  }

  /// "JUN 2025": the month and year the entry was made.
  static String _since(DateTime d) {
    const months = [
      'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
      'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
    ];
    return '${months[d.month - 1]} ${d.year}';
  }

  static String _tagLabel(String tag) => switch (tag) {
        'food-loving' => 'Food-loving',
        'keeps-distance' => 'Keeps distance',
        'avoid' => 'Avoid',
        _ => '${tag[0].toUpperCase()}${tag.substring(1)}',
      };
}

/// Swipeable photo gallery from the photo docs, falling back to the inline
/// hero (older dogs) and then a placeholder (F006-T2/T5). Registrants get an
/// add-photo affordance (F006-T4, composing F-004).
class _Gallery extends ConsumerStatefulWidget {
  const _Gallery({required this.dog});

  final Dog dog;

  @override
  ConsumerState<_Gallery> createState() => _GalleryState();
}

class _GalleryState extends ConsumerState<_Gallery>
    with SingleTickerProviderStateMixin {
  /// Made for the gallery's width (the next print peeks at the edge) and
  /// made again only when that width changes.
  PageController? _pages;
  var _page = 0;

  /// The pause before the one-time nudge, so the sheet has settled first.
  /// A ticker, not a timer: it stops with the gallery. Made only when a
  /// nudge is owed (never in dispose, where a ticker can't be created).
  AnimationController? _nudgeWait;
  var _nudgeAsked = false;

  /// The person swiped: no nudge, or none of what is left of it.
  var _touched = false;

  @override
  void dispose() {
    _nudgeWait?.dispose();
    _pages?.dispose();
    super.dispose();
  }

  PageController _controllerFor(double fraction) {
    final old = _pages;
    if (old != null && (old.viewportFraction - fraction).abs() < 0.005) {
      return old;
    }
    final next = PageController(viewportFraction: fraction, initialPage: _page);
    _pages = next;
    // The PageView lets go of the old one in this frame.
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    return next;
  }

  void _goTo(int i) {
    final pages = _pages;
    if (pages == null || !pages.hasClients) return;
    _touched = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      pages.jumpToPage(i);
    } else {
      pages.animateToPage(i,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic);
    }
  }

  /// The one-time nudge (R9-6): the print slides a little towards the next
  /// one and back, the first time a dog with two or more photos opens on
  /// this install. Never with Reduce Motion, never once the person swiped.
  Future<void> _nudge() async {
    if (!mounted) return;
    try {
      final wait = _nudgeWait ??= AnimationController(
          vsync: this, duration: const Duration(milliseconds: 700));
      await wait.forward(from: 0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted || _touched) return;
    if (!await ref.read(swipeHintProvider).claim()) return;
    final pages = _pages;
    if (!mounted || _touched || pages == null || !pages.hasClients) return;
    final base = pages.position.pixels;
    final reach =
        pages.position.viewportDimension * pages.viewportFraction * kNudgeReach;
    await pages.animateTo(base + reach,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic);
    if (!mounted || _touched || !pages.hasClients) return;
    await pages.animateTo(base,
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeInOutCubic);
  }

  /// The dog's gallery photos as last built, key first.
  List<DogPhotoDoc> _shown = const [];

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Add photo (sb26): camera or library, up to [kMaxDogPhotos] in all, with
  /// the wizard's check (Apple Vision: a dog, big and sharp enough). A photo
  /// it flags is asked about, not refused, as in the wizard; the AI service's
  /// own gate decides whether scans can use it.
  Future<void> _addPhotos() async {
    final me = ref.read(currentUserProvider);
    if (me == null) return;
    final room = kMaxDogPhotos - _shown.length;
    if (room <= 0) {
      Haptics.warning();
      _say('A dog has at most $kMaxDogPhotos photos. Remove one first.');
      return;
    }
    final source = await showSpringSheet<ImageSource>(
      context: context,
      builder: (context, scroll) => _PhotoSourceSheet(scroll: scroll),
    );
    if (source == null || !mounted) return;
    final picked = <Uint8List>[];
    if (source == ImageSource.camera) {
      final bytes = await ref.read(imageCaptureProvider)(ImageSource.camera);
      if (bytes != null) picked.add(bytes);
    } else {
      await for (final bytes in ref.read(galleryPickProvider)(room)) {
        picked.add(bytes);
      }
    }
    if (picked.isEmpty || !mounted) return;

    final vision = ref.read(dogVisionProvider);
    final tags = [
      for (final bytes in picked) ?photoCheckTag((await vision.check(bytes)).verdict),
    ];
    if (!mounted) return;
    if (tags.isNotEmpty) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AddFlaggedPhotoDialog(
            tags: tags, count: picked.length),
      );
      if (go != true || !mounted) return;
    }
    // A failed upload says so, with the warning haptic (spec §4).
    final repo = ref.read(dogRepositoryProvider);
    try {
      final held = await whileBusy(
          context,
          () => repo.addBodyPhotos(widget.dog.id, picked.take(room).toList(),
              uploadedBy: me.uid));
      if (held > 0) {
        _say(held == 1
            ? 'One photo is waiting for a quick review before it shows.'
            : '$held photos are waiting for a quick review before they show.');
      }
    } on PhotoTooLargeException {
      Haptics.warning();
      _say('That photo is too large. Try another one.');
      return;
    } on PhotoNotAllowedException catch (e) {
      Haptics.warning();
      _say(e.message);
      ref.invalidate(dogPhotosProvider(widget.dog.id)); // any before it saved
      return;
    } catch (_) {
      Haptics.warning();
      _say("That didn't save. Try again.");
      return;
    }
    ref.invalidate(dogPhotosProvider(widget.dog.id));
  }

  /// Remove (sb26): asks first, then the AI service deletes the photo, its
  /// Storage object and its vector. A dog keeps [kMinDogPhotos]. Removing
  /// the key photo makes the next photo the key first (its hero and map
  /// thumbnail are cut here, on the phone), then removes it.
  Future<void> _remove(DogPhotoDoc doc, {required bool isKey}) async {
    final dog = widget.dog;
    if (_shown.length <= kMinDogPhotos) {
      Haptics.warning();
      _say('${dog.name} needs at least $kMinDogPhotos photos. '
          'Add one before you remove one.');
      return;
    }
    DogPhotoDoc? nextKey;
    if (isKey) {
      for (final other in _shown) {
        if (other.id != doc.id && other.inlineData != null) {
          nextKey = other;
          break;
        }
      }
      if (nextKey == null) {
        _say('Make another photo the key photo first.');
        return;
      }
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => RemovePhotoDialog(dogName: dog.name, isKey: isKey),
    );
    if (ok != true || !mounted) return;

    final repo = ref.read(dogRepositoryProvider);
    Future<void> removeIt() async {
      final next = nextKey;
      if (next != null) {
        final bytes = base64Decode(next.inlineData!);
        final frame = next.frame ?? await _defaultFrame(bytes);
        if (frame == null) throw StateError('No frame for the next key photo');
        await repo.setKeyPhoto(dog.id,
            photoId: next.id, photo: bytes, frame: frame);
      }
      await repo.deletePhoto(dog.id, doc.id);
    }

    try {
      await whileBusy(context, removeIt);
    } on PhotoKeptException catch (e) {
      Haptics.warning();
      _say(e.reason == PhotoKeptReason.keyPhoto
          ? 'Make another photo the key photo first.'
          : '${dog.name} needs at least $kMinDogPhotos photos. '
              'Add one before you remove one.');
      return;
    } catch (_) {
      Haptics.warning();
      _say("That didn't save. Try again.");
      return;
    }
    if (!mounted) return;
    ref.invalidate(dogByIdProvider(dog.id));
    ref.invalidate(dogPhotosProvider(dog.id));
    final pages = _pages;
    if (isKey && pages != null && pages.hasClients) pages.jumpToPage(0);
    _say('Photo removed.');
  }

  /// The frame [doc] has now: its own, else (the key photo of a dog from
  /// before every photo had one) the dog's key frame.
  KeyFrame? _frameOf(DogPhotoDoc doc, {required bool isKey}) =>
      doc.frame ?? (isKey ? widget.dog.keyFrame : null);

  /// The largest frame of [bytes]' orientation centred on the dog's face
  /// (ADR-0025), or the middle when the phone finds none.
  Future<KeyFrame?> _defaultFrame(Uint8List bytes) async {
    final size = jpegSize(bytes);
    if (size == null) return null;
    final face = (await ref.read(dogVisionProvider).check(bytes)).face;
    return KeyFrame.around(size.width, size.height,
        focusX: face?.x ?? 0.5, focusY: face?.y ?? 0.5);
  }

  /// Frames [doc], any photo. The key photo's hero is cut again with it.
  Future<void> _frame(DogPhotoDoc doc, {required bool isKey}) async {
    final bytes = base64Decode(doc.inlineData!);
    final fallback = await _defaultFrame(bytes);
    if (fallback == null || !mounted) return;
    final frame = await showKeyPhotoFramer(context,
        bytes: bytes,
        initial: _frameOf(doc, isKey: isKey) ?? fallback,
        fallback: fallback);
    if (frame == null || !mounted) return;
    final repo = ref.read(dogRepositoryProvider);
    await _save(() => isKey
        ? repo.setKeyPhoto(widget.dog.id,
            photoId: doc.id, photo: bytes, frame: frame)
        : repo.setPhotoFrame(widget.dog.id, photoId: doc.id, frame: frame));
  }

  /// Makes [doc] the key photo, with the frame it already has.
  Future<void> _makeKey(DogPhotoDoc doc) async {
    final bytes = base64Decode(doc.inlineData!);
    final frame = doc.frame ?? await _defaultFrame(bytes);
    if (frame == null || !mounted) return;
    final saved = await _save(() => ref.read(dogRepositoryProvider).setKeyPhoto(
        widget.dog.id,
        photoId: doc.id,
        photo: bytes,
        frame: frame));
    final pages = _pages;
    if (saved && pages != null && pages.hasClients) pages.jumpToPage(0);
  }

  Future<bool> _save(Future<void> Function() write) async {
    try {
      await whileBusy(context, write);
      ref.invalidate(dogByIdProvider(widget.dog.id));
      ref.invalidate(dogPhotosProvider(widget.dog.id));
      return true;
    } catch (e) {
      if (mounted) {
        Haptics.warning();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(e is PhotoNotAllowedException
                ? e.message
                : "That didn't save. Try again.")));
      }
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final dog = widget.dog;
    final me = ref.watch(currentUserProvider);
    final isRegistrant =
        me != null && dog.registeredBy.isNotEmpty && me.uid == dog.registeredBy;
    final photos = ref.watch(dogPhotosProvider(dog.id));

    final bodyPhotos = photos.maybeWhen(
      data: (docs) => [
        for (final doc in docs)
          // Nose photos stored before 2026-11-13 stay out of the gallery.
          if (doc.type != 'nose') doc,
      ],
      orElse: () => const <DogPhotoDoc>[],
    );
    // The key photo leads. Dogs from before key photos: the first one.
    final keyAt = bodyPhotos.indexWhere((d) => d.id == dog.primaryPhotoId);
    if (keyAt > 0) bodyPhotos.insert(0, bodyPhotos.removeAt(keyAt));
    _shown = List.unmodifiable(bodyPhotos);
    final page = bodyPhotos.isEmpty ? 0 : _page.clamp(0, bodyPhotos.length - 1);
    final many = bodyPhotos.length > 1;
    if (many && !_nudgeAsked && !MediaQuery.disableAnimationsOf(context)) {
      _nudgeAsked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _nudge());
    }

    Widget gallery;
    if (bodyPhotos.isEmpty) {
      // Pre-wizard dogs carry only the inline hero; DogPhoto handles the
      // no-photo placeholder too.
      gallery = Center(
        child: TapedPhoto(
          photo: DogPhoto(dog: dog, size: 220, borderRadius: 2),
        ),
      );
    } else {
      // Each photo at its own frame's shape (portrait or landscape), so the
      // profile shows exactly what was framed.
      // With more than one, each page is narrower than the screen so the
      // next print peeks at the edge (R9-6); a tap on it goes there.
      gallery = LayoutBuilder(builder: (context, box) {
        final pages =
            _controllerFor(photoPageFraction(box.maxWidth, bodyPhotos.length));
        return SizedBox(
          height: kGalleryHeight,
          child: NotificationListener<ScrollStartNotification>(
            onNotification: (n) {
              if (n.dragDetails != null) _touched = true;
              return false;
            },
            child: PageView(
              key: const Key('dog-photos'),
              controller: pages,
              onPageChanged: (i) => setState(() => _page = i),
              children: [
                for (var i = 0; i < bodyPhotos.length; i++)
                  Center(
                    child: GestureDetector(
                      onTap: i == page ? null : () => _goTo(i),
                      child: TapedPhoto(
                        padding: many ? kPeekPrintPadding : kPrintPadding,
                        photo: _GalleryPhoto(
                            doc: bodyPhotos[i],
                            frame: _frameOf(bodyPhotos[i], isKey: i == 0)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      });
    }

    // Only inline photos can be framed: the bytes are already here.
    final current = bodyPhotos.isEmpty ? null : bodyPhotos[page];
    final canFrame = current?.inlineData != null;
    return Column(
      children: [
        gallery,
        if (many)
          PhotoPageCues(
            count: bodyPhotos.length,
            page: page,
            onSelect: _goTo,
            seed: widget.dog.id,
          ),
        if (isRegistrant) ...[
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              if (canFrame)
                TextButton.icon(
                  onPressed: () => _frame(current!, isKey: page == 0),
                  icon: Icon(PhosphorIcons.crosshair(), size: 18),
                  label: const Text('Frame'),
                ),
              if (canFrame && page > 0)
                TextButton.icon(
                  onPressed: () => _makeKey(current!),
                  icon: Icon(PhosphorIcons.checkCircle(), size: 18),
                  label: const Text('Make key'),
                ),
              TextButton.icon(
                key: const Key('add-photo'),
                onPressed: _addPhotos,
                icon: Icon(PhosphorIcons.image(), size: 18),
                label: const Text('Add photo'),
              ),
              if (current != null)
                TextButton.icon(
                  key: const Key('remove-photo'),
                  onPressed: () => _remove(current, isKey: page == 0),
                  icon: Icon(PhosphorIcons.trash(), size: 18),
                  label: const Text('Remove'),
                ),
            ],
          ),
        ],
        // Anyone else can report the photo on screen (ADR-0051): a few
        // reports, or one from a trusted reviewer, hide it until reviewed.
        if (me != null && !isRegistrant && current != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const Key('report-photo'),
              onPressed: () => reportWithReason(
                context,
                (reason) => ref
                    .read(commentsControllerProvider(dog.id))
                    .reportDog(dog, reason, photoId: current.id),
              ),
              icon: Icon(PhosphorIcons.flag(), size: 18),
              label: const Text('Report photo'),
            ),
          ),
      ],
    );
  }
}

/// The short tag the wizard puts on a photo Apple Vision flags
/// (register_screen.dart `verdictTag`), or null when it looks fine or the
/// phone can't tell.
String? photoCheckTag(DogVerdict verdict) => switch (verdict) {
      DogVerdict.noDog => 'NO DOG?',
      DogVerdict.tooSmall => 'TOO SMALL',
      DogVerdict.tooBlurry => 'BLURRY',
      _ => null,
    };

/// Add photo's two ways in (sb26): the camera or the photo library.
class _PhotoSourceSheet extends StatelessWidget {
  const _PhotoSourceSheet({required this.scroll});

  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    return ListView(
      controller: scroll,
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
      children: [
        ListTile(
          key: const Key('add-photo-camera'),
          leading: Icon(PhosphorIcons.camera()),
          title: const Text('Take a photo'),
          onTap: () => Navigator.of(context).pop(ImageSource.camera),
        ),
        ListTile(
          key: const Key('add-photo-library'),
          leading: Icon(PhosphorIcons.images()),
          title: const Text('Choose from library'),
          onTap: () => Navigator.of(context).pop(ImageSource.gallery),
        ),
      ],
    );
  }
}

/// Asked before adding a photo Apple Vision flagged (sb26).
class AddFlaggedPhotoDialog extends StatelessWidget {
  const AddFlaggedPhotoDialog(
      {required this.tags, required this.count, super.key});

  final List<String> tags;
  final int count;

  @override
  Widget build(BuildContext context) {
    final one = count == 1;
    return AlertDialog(
      title: Text(one ? 'Add this photo?' : 'Add these photos?'),
      content: Text(one
          ? 'It may not show the dog clearly (${tags.first}). '
              'Scans match best on clear photos.'
          : '${tags.length} of them may not show the dog clearly '
              '(${tags.toSet().join(', ')}). Scans match best on clear photos.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Add anyway'),
        ),
      ],
    );
  }
}

/// Asked before a photo is removed (sb26).
class RemovePhotoDialog extends StatelessWidget {
  const RemovePhotoDialog(
      {required this.dogName, required this.isKey, super.key});

  final String dogName;
  final bool isKey;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return AlertDialog(
      title: const Text('Remove this photo?'),
      content: Text([
        "It goes from $dogName's page, and scans stop matching it.",
        if (isKey) 'The next photo becomes the key photo.',
      ].join(' ')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const Key('remove-photo-confirm'),
          style: TextButton.styleFrom(foregroundColor: t.redPencil),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Remove'),
        ),
      ],
    );
  }
}

/// One gallery photo: renders inline base64 for legacy (pre-Storage) docs,
/// or resolves a Storage download URL for `storagePath` docs — a photo doc
/// carries exactly one of the two (data-model.md, TD-BETA-PHOTO).
class _GalleryPhoto extends StatefulWidget {
  const _GalleryPhoto({required this.doc, this.frame});

  final DogPhotoDoc doc;

  /// The photo's frame; null shows the middle of the photo, framed the way
  /// the framer starts (4:3 landscape, 3:4 portrait).
  final KeyFrame? frame;

  @override
  State<_GalleryPhoto> createState() => _GalleryPhotoState();
}

class _GalleryPhotoState extends State<_GalleryPhoto> {
  /// Resolved once per photo doc, not once per build. Built inline in `build()`
  /// this kicked off a fresh `getDownloadURL()` network round-trip on every
  /// rebuild — and a PageView rebuilds on every swipe — so swiping the gallery
  /// re-fetched URLs it already had and flashed the spinner over a photo that
  /// was already on screen (BUG-025).
  late Future<String>? _url = _resolve();

  static const _broken = _BrokenPhoto();

  /// The inline photo, decoded once per photo doc, not on every swipe.
  late Uint8List? _bytes = _decode();

  Uint8List? _decode() {
    final inline = widget.doc.inlineData;
    if (inline == null) return null;
    try {
      return base64Decode(inline);
    } catch (_) {
      return null;
    }
  }

  Future<String>? _resolve() {
    final path = widget.doc.storagePath;
    if (path == null) return null;
    if (kSupabase) {
      final url = dogPhotoUrl(path);
      return url == null ? null : Future.value(url);
    }
    return FirebaseStorage.instance.ref(path).getDownloadURL();
  }

  @override
  void didUpdateWidget(_GalleryPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A recycled element pointed at a different photo must re-resolve — but
    // only then.
    if (oldWidget.doc.storagePath != widget.doc.storagePath) {
      _url = _resolve();
    }
    if (oldWidget.doc.inlineData != widget.doc.inlineData) _bytes = _decode();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) {
      final size = jpegSize(bytes);
      if (size == null) {
        return AspectRatio(
          aspectRatio: 4 / 3,
          child: Image.memory(bytes,
              cacheWidth: decodeWidth(context),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => _broken),
        );
      }
      final frame =
          widget.frame ?? KeyFrame.around(size.width, size.height);
      return AspectRatio(
        aspectRatio: frame.w * size.width / (frame.h * size.height),
        child: FramedPhoto(bytes: bytes, frame: frame),
      );
    }
    final url = _url;
    if (url == null) return const AspectRatio(aspectRatio: 4 / 3, child: _broken);
    return AspectRatio(aspectRatio: 4 / 3, child: FutureBuilder<String>(
      future: url,
      builder: (context, snapshot) {
        // A permanently-failed lookup (deleted object, rules denial, offline)
        // must land on the broken-image tile, not spin forever.
        if (snapshot.hasError) return _broken;
        final resolved = snapshot.data;
        if (resolved == null) {
          return const SkeletonBlock(
            width: double.infinity,
            height: double.infinity,
            radius: 2,
          );
        }
        return Image.network(
          resolved,
          cacheWidth: decodeWidth(context),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _broken,
        );
      },
    ));
  }
}

class _BrokenPhoto extends StatelessWidget {
  const _BrokenPhoto();

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return ColoredBox(
      color: t.skeleton,
      child: Center(
        child: Icon(PhosphorIcons.imageBroken(), color: t.inkMuted),
      ),
    );
  }
}

class _Attribution extends ConsumerWidget {
  const _Attribution({required this.dog});

  final Dog dog;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    // Deleted accounts leave registeredBy empty → "a neighbor" (AC5); a
    // missing/unreadable profile doc gets the same warm fallback.
    final name = dog.registeredBy.isEmpty
        ? null
        : ref.watch(registrantNameProvider(dog.registeredBy)).value;

    final when = dog.createdAt == null
        ? ''
        : ' · ${dog.createdAt!.day}/${dog.createdAt!.month}/${dog.createdAt!.year}';

    return Text(
      'Registered by ${name ?? 'a neighbor'}$when',
      style: theme.textTheme.bodyMedium
          ?.copyWith(color: context.snout.inkMuted),
    );
  }
}

class _Facts extends StatelessWidget {
  const _Facts({required this.dog});

  final Dog dog;

  @override
  Widget build(BuildContext context) {
    final value = Theme.of(context)
        .textTheme
        .bodyLarge
        ?.copyWith(fontWeight: FontWeight.w600);
    // R9-10: the facts as a pencil group, seeded by the dog.
    return Ledger(seed: 'facts-${dog.id}', rows: [
      ('Sex', Text(_cap(dog.sex), style: value)),
      ('Age', Text(_cap(dog.ageBand), style: value)),
      ('Ear notch', Text(_cap(dog.earNotch), style: value)),
      ('Collar', Text(_cap(dog.collar), style: value)),
      if (dog.areaLabel != null && dog.areaLabel!.isNotEmpty)
        ('Area', Text(dog.areaLabel!, style: value)),
    ]);
  }

  static String _cap(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
}

/// The location picker over the dog's saved place. It opens on the map pin's
/// cell when the dog is on the map, or on the middle of its ~5 km area when
/// the place was set in round 3 or later. An older place (no `homeSource`,
/// likely where the phone was) opens on the area text instead, so saving
/// puts the dog where its area is.
class _HomePicker extends ConsumerWidget {
  const _HomePicker(
      {required this.dog, required this.kind, required this.onChanged});

  final Dog dog;
  final DogKind kind;
  final ValueChanged<PickedLocation> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pin = ref.watch(dogPinProvider(dog.id));
    if (pin.isLoading) return const SizedBox(height: 56);
    final cell = pin.value?.cell;
    String? start;
    if (cell != null && kind.isPinCell(cell)) {
      // An older, coarser pin starts at its centre and is saved finer.
      start = pinCellAt(cell);
    } else if (dog.homeSource != null && dog.approxGeohash != null) {
      start = pinCellAt(dog.approxGeohash!);
    }
    return LocationPicker(
      key: ValueKey(kind),
      kind: kind,
      dogName: dog.name,
      initialAreaLabel: dog.areaLabel ?? '',
      initialCity: dog.city ?? '',
      initialCell: start,
      onChanged: onChanged,
    );
  }
}

/// Opens the owner's Edit sheet for [dog]. The profile's pencil and the
/// Edit item in My Dogs' ⋯ menu both come through here, so they open the
/// same sheet.
Future<void> showEditDogSheet(BuildContext context, WidgetRef ref, Dog dog) =>
    _EditSheet.show(context, ref, dog);

/// Registrant edit sheet (F006-T4): the wizard's field widgets over the
/// existing values; Save persists via the repository and the profile
/// re-renders from what Firestore actually stored.
class _EditSheet extends ConsumerStatefulWidget {
  const _EditSheet({required this.dog, required this.scroll});

  final Dog dog;
  final ScrollController scroll;

  /// A spring sheet (round 5): only a fling down or a drag past half its
  /// height closes it, so a fast swipe up while editing never loses the edit.
  static Future<void> show(BuildContext context, WidgetRef ref, Dog dog) {
    return showSpringSheet<void>(
      context: context,
      heightFactor: 0.85,
      builder: (context, scroll) => _EditSheet(dog: dog, scroll: scroll),
    );
  }

  @override
  ConsumerState<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends ConsumerState<_EditSheet> {
  late String _name = widget.dog.name;
  late String _sex = widget.dog.sex;
  late String _ageBand = widget.dog.ageBand;
  late String _earNotch = widget.dog.earNotch;
  late String _collar = widget.dog.collar;
  late final List<String> _tags = [...widget.dog.temperamentTags];
  late String _notes = widget.dog.notes ?? '';
  // Where the dog lives (round 3): the picker's latest report. Only a place
  // the person set here (a source) is saved; the one the dog already has is
  // left alone.
  late String _area = widget.dog.areaLabel ?? '';
  late String _city = widget.dog.city ?? '';
  String? _cell;
  String? _source;
  bool _placeReady = true;
  // Seeded from the registrant's own answer only. A dog whose breed line comes
  // from the AI estimate opens this sheet with the field *empty*, so saving
  // doesn't silently convert a machine guess into the registrant's statement.
  late String? _breedLabel = widget.dog.breedLabel;
  late DogKind? _kind = widget.dog.kind;
  bool _saving = false;

  bool get _valid =>
      _placeReady &&
      _name.trim().isNotEmpty &&
      _name.trim().length <= 40 &&
      _notes.trim().length <= 280;

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(dogRepositoryProvider).updateDetails(
            widget.dog.id,
            DogDetails(
              name: _name.trim(),
              sex: _sex,
              ageBand: _ageBand,
              earNotch: _earNotch,
              collar: _collar,
              temperamentTags: _tags,
              notes: _notes.trim().isEmpty ? null : _notes.trim(),
              areaLabel: _area.trim().isEmpty ? null : _area.trim(),
              city: _city.trim().isEmpty ? null : _city.trim(),
              breedLabel: _breedLabel,
              kind: _kind,
            ),
            place: _cell != null && _source != null
                ? HomePlace(cell: _cell!, source: _source!)
                : null,
          );
      // Re-render from persisted truth, not local optimism (AC4).
      ref.invalidate(dogByIdProvider(widget.dog.id));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        Haptics.warning();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'Sorry, that didn’t save. Check your connection and try again.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
        controller: widget.scroll,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Edit ${widget.dog.name}',
                    style: theme.textTheme.titleLarge),
              ),
              AsyncButton.filled(
                busy: _saving,
                onPressed: !_valid ? null : _save,
                child: const Text('Save'),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.m),
          TextFormField(
            initialValue: _name,
            textCapitalization: TextCapitalization.words,
            maxLength: 40,
            decoration: const InputDecoration(
              labelText: 'Name *',
              counterText: '',
            ),
            onChanged: (v) => setState(() => _name = v),
          ),
          const SizedBox(height: AppSpace.m),
          ChoiceField(
            label: 'Street dog or pet?',
            value: _kind?.name ?? '',
            options: {
              for (final k in DogKind.values) k.name: kindLabel(k),
            },
            onChanged: (v) => setState(() => _kind = DogKind.parse(v)),
          ),
          if (widget.dog.kind != null && _kind != widget.dog.kind) ...[
            const SizedBox(height: AppSpace.xs),
            Text(
              'If ${widget.dog.name} is on the map, this takes them off it. '
              'You can put them back from their profile.',
              style: theme.textTheme.bodySmall?.copyWith(
                  color: context.snout.inkMuted, height: 1.4),
            ),
          ],
          const SizedBox(height: AppSpace.m),
          ChoiceField(
            label: 'Sex',
            value: _sex,
            options: const {
              'male': 'Male',
              'female': 'Female',
              'unknown': 'Unknown',
            },
            onChanged: (v) => setState(() => _sex = v),
          ),
          const SizedBox(height: AppSpace.m),
          ChoiceField(
            label: 'Age',
            value: _ageBand,
            options: const {
              'puppy': 'Puppy',
              'adult': 'Adult',
              'senior': 'Senior',
              'unknown': 'Unknown',
            },
            onChanged: (v) => setState(() => _ageBand = v),
          ),
          const SizedBox(height: AppSpace.m),
          ChoiceField(
            label: 'Ear notch (sterilised marker)',
            value: _earNotch,
            options: const {'yes': 'Yes', 'no': 'No', 'unsure': 'Unsure'},
            onChanged: (v) => setState(() => _earNotch = v),
          ),
          const SizedBox(height: AppSpace.m),
          ChoiceField(
            label: 'Collar',
            value: _collar,
            options: const {'yes': 'Yes', 'no': 'No', 'unsure': 'Unsure'},
            onChanged: (v) => setState(() => _collar = v),
          ),
          const SizedBox(height: AppSpace.m),
          BreedField(
            value: _breedLabel,
            onChanged: (v) => setState(() => _breedLabel = v),
          ),
          const SizedBox(height: AppSpace.m),
          Text('TEMPERAMENT',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: context.snout.inkMuted)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final tag in kTemperamentVocab)
                FilterChip(
                  label: Text(_Profile._tagLabel(tag)),
                  selected: _tags.contains(tag),
                  onSelected: (_) {
                    Haptics.selection();
                    setState(() {
                      _tags.contains(tag) ? _tags.remove(tag) : _tags.add(tag);
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: AppSpace.m),
          Text('WHERE ${widget.dog.name.toUpperCase()} LIVES',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: context.snout.inkMuted)),
          const SizedBox(height: 8),
          if (_kind == null)
            Text(
              'Say whether ${widget.dog.name} is a street dog or a pet first.',
              style: theme.textTheme.bodyLarge
                  ?.copyWith(color: context.snout.inkMuted),
            )
          else
            _HomePicker(
              dog: widget.dog,
              kind: _kind!,
              onChanged: (p) => setState(() {
                _area = p.areaLabel;
                _city = p.city;
                _cell = p.cell;
                _source = p.source;
                _placeReady = p.ready || (p.source == null && !p.busy);
              }),
            ),
          const SizedBox(height: AppSpace.m),
          TextFormField(
            initialValue: _notes,
            maxLength: 280,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Notes',
            ),
            onChanged: (v) => setState(() => _notes = v),
          ),
        ],
    );
  }
}
