import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/state/told.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/images/key_frame.dart';
import '../../../core/format/dog_id.dart';
import '../../../core/format/text_limits.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/motion/springs.dart';
import '../../../core/state/keep_for.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/location/place_trust.dart' show PlaceSource;
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/breed_field.dart';
import '../../../core/widgets/decode_width.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../core/widgets/choice_field.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../core/widgets/key_photo_framer.dart';
import '../../../core/widgets/notebook/notebook_message.dart';
import '../../../core/widgets/notebook/notebook_objects.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/supabase/refusal.dart';
import '../../../data/users/user_repository.dart';
import '../../../data/users/username_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../comments/application/comment_filter.dart';
import '../../my_dogs/application/my_dogs_providers.dart';
import '../../comments/application/comments_controller.dart';
import '../../comments/presentation/dog_comments_section.dart';
import '../../confirmations/presentation/sightings_review.dart'
    show LearnedPhotosSection;
import '../../comments/presentation/report_sheet.dart';
import '../../../data/map/map_pin_repository.dart' show dogPinProvider;
import '../../map/data/pin_cache.dart';
import '../../map/data/place_namer.dart';
import '../../map/presentation/dog_map_row.dart';
import '../../map/presentation/location_picker.dart';
import '../../map/presentation/map_share.dart';
import '../application/identity_line.dart';
import '../application/swipe_hint.dart';
import 'breed_knowledge_block.dart';
import 'photo_editor.dart';
import 'photo_pages.dart';
import 'remove_dog.dart';
import '../../../core/env/backend.dart';
import '../../../core/widgets/busy.dart';
import '../../avatar/application/avatar_controller.dart';
import '../../avatar/presentation/avatar_sheet.dart';
import '../../avatar/presentation/user_avatar.dart';

/// Loads a single dog by id. Invalidated after registrant edits so the profile
/// re-renders what was actually persisted (F-006 AC4). autoDispose: a page
/// opened again reads the dog again, so a change made since (a new "avoid"
/// tag, another person's edit) shows; it was kept for the whole session (M23).
/// Kept a minute after the last row or page using it, so a list scrolled
/// back doesn't read every dog again.
final dogByIdProvider = FutureProvider.autoDispose.family<Dog?, String>(
  (ref, id) {
    keepFor(ref, kPageKeep);
    return ref.watch(dogRepositoryProvider).getDog(id);
  },
);

/// The dog for its page: until the read answers, or when it can't, the copy
/// My dogs already holds, so the page opens at once. The read's answer wins,
/// "gone" included. A failed read keeps its error while it is tried again, so
/// an old copy never looks as if an edit was lost; [AsyncValue.value] still
/// has that copy.
AsyncValue<Dog?> watchDogForPage(WidgetRef ref, String id) {
  final read = ref.watch(dogByIdProvider(id));
  if (!read.hasValue && ref.exists(myDogsProvider)) {
    // With no answer to come, the copy follows the list: it is live.
    final mine =
        read.hasError ? ref.watch(myDogsProvider) : ref.read(myDogsProvider);
    for (final dog in mine.value ?? const <Dog>[]) {
      if (dog.id == id) return AsyncData<Dog?>(dog);
    }
  }
  return read;
}

/// "Registered by …" attribution. Null resolves to a fallback in the UI;
/// signed-out readers can't read `users/` (rules) and simply get the fallback.
final registrantNameProvider = FutureProvider.family<String?, String>(
  (ref, uid) {
    if (uid.isEmpty) return Future.value(null);
    // Your own name, changed in Settings: read it again.
    ref.watch(currentUserProvider.select((u) => u?.uid == uid ? u?.displayName : null));
    return ref.watch(userRepositoryProvider).displayNameOf(uid);
  },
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
      // Told at once, not after the ten retries (sb47).
      skipLoadingOnReload: true,
      loading: () => scroll(const Loading(child: Padding(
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
      ))),
      error: (_, _) => scroll(NotebookMessage(
        error: true,
        title: 'Sorry, we couldn’t load this dog right now.',
        subtitle: 'Check your connection and try again.',
        action: AsyncButton.outlined(
          buttonKey: const Key('dog-retry'),
          onPressed: () => readAgain(ref, dogByIdProvider(dogId),
              () => ref.invalidate(dogByIdProvider(dogId))),
          child: const Text('Try again'),
        ),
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
              child: ReadApart(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Heading(Text(dog.name,
                            key: nameKey,
                            style: theme.textTheme.displaySmall)),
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
              )),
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
          Heading(Text('NOTES',
              style: theme.textTheme.labelSmall?.copyWith(color: t.inkMuted))),
          const SizedBox(height: 6),
          Text(dog.notes!,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.45)),
        ],
        if (isRegistrant) LearnedPhotosSection(dog: dog),
        const SizedBox(height: AppSpace.l),
        _Attribution(dog: dog),
        // The key: a line more or less above it (notes) must not make it anew,
        // with the comment being written gone.
        DogCommentsSection(
            key: const Key('dog-comments'),
            dogId: dog.id,
            readOnly: dog.isArchived),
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

  /// The frame [doc] has now: its own, else (the key photo of a dog from
  /// before every photo had one) the dog's key frame.
  KeyFrame? _frameOf(DogPhotoDoc doc, {required bool isKey}) =>
      doc.frame ?? (isKey ? widget.dog.keyFrame : null);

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
                    // With more than one, the cues below say which photo this
                    // is and move between them: the peeking edge would only
                    // be a button with no name.
                    child: Semantics(
                      image: !many,
                      label: many ? null : 'Photo of ${dog.name}',
                      excludeSemantics: true,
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
                  ),
              ],
            ),
          ),
        );
      });
    }

    final current = bodyPhotos.isEmpty ? null : bodyPhotos[page];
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
        // Anyone else can report the photo on screen (ADR-0052): a few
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

/// One gallery photo: renders inline base64 for legacy (pre-Storage) docs,
/// or resolves a Storage download URL for `storagePath` docs — a photo doc
/// carries exactly one of the two (data-model.md, TD-BETA-PHOTO).
class _GalleryPhoto extends ConsumerStatefulWidget {
  const _GalleryPhoto({required this.doc, this.frame});

  final DogPhotoDoc doc;

  /// The photo's frame; null shows the middle of the photo, framed the way
  /// the framer starts (4:3 landscape, 3:4 portrait).
  final KeyFrame? frame;

  @override
  ConsumerState<_GalleryPhoto> createState() => _GalleryPhotoState();
}

class _GalleryPhotoState extends ConsumerState<_GalleryPhoto> {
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

  /// A stored photo with a frame is fetched as bytes once, so it shows as it
  /// was framed (M6); the bare URL can only be cropped from the middle. While
  /// it comes, a placeholder; if it can't be had, the URL as before.
  bool _fetching = false;

  void _fetchFramed() {
    final doc = widget.doc;
    if (_bytes != null || widget.frame == null || doc.storagePath == null) return;
    _fetching = true;
    ref
        .read(photoBytesProvider)(doc)
        .catchError((Object _) => null)
        .then((b) {
      if (!mounted || widget.doc.storagePath != doc.storagePath) return;
      setState(() {
        _fetching = false;
        if (b != null && jpegSize(b) != null) _bytes = b;
      });
    });
  }

  @override
  void initState() {
    super.initState();
    _fetchFramed();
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
    if (oldWidget.doc.storagePath != widget.doc.storagePath ||
        oldWidget.doc.inlineData != widget.doc.inlineData) {
      if (oldWidget.doc.storagePath != widget.doc.storagePath) _url = _resolve();
      _bytes = _decode();
      _fetching = false;
      _fetchFramed();
    } else if (oldWidget.frame == null && widget.frame != null) {
      _fetchFramed();
    }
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
    if (_fetching) {
      return const AspectRatio(
        aspectRatio: 4 / 3,
        child: SkeletonBlock(
            width: double.infinity, height: double.infinity, radius: 2),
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
    // Their username beside it, once they have picked one (sb39).
    final handle = name == null
        ? null
        : ref.watch(usernameOfProvider(dog.registeredBy)).value;

    final when = dog.createdAt == null
        ? ''
        : ' · ${dog.createdAt!.day}/${dog.createdAt!.month}/${dog.createdAt!.year}';

    final line = Text(
      'Registered by ${name ?? 'a neighbor'}'
      '${handle == null ? '' : ' (@$handle)'}$when',
      style: theme.textTheme.bodyMedium
          ?.copyWith(color: context.snout.inkMuted),
    );
    // Their profile photo, when they have one (sb31 item 5); tap to see it
    // larger, and to report it.
    final uid = dog.registeredBy;
    if (uid.isEmpty || !ref.watch(hasAvatarProvider(uid))) return line;
    return Row(
      children: [
        GestureDetector(
          key: const Key('attribution-avatar'),
          onTap: () => unawaited(showAvatarViewer(context,
              uid: uid, name: name ?? 'A neighbor', dogId: dog.id)),
          child: UserAvatar(uid: uid, size: 28, fallback: const SizedBox.square(dimension: 28)),
        ),
        const SizedBox(width: 8),
        Expanded(child: line),
      ],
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
      {required this.dog,
      required this.kind,
      required this.words,
      required this.picked,
      required this.onChanged});

  final Dog dog;
  final DogKind kind;

  /// What the place is called now, picked or not: the sheet rewords it when
  /// the kind changes.
  final PlaceWords words;

  /// The place picked in this sheet. The sheet keeps it, not this row: the
  /// list builds the row anew when it was scrolled away, and when a line above
  /// it comes or goes.
  final PickedLocation? picked;
  final ValueChanged<PickedLocation> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pin = ref.watch(dogPinProvider(dog.id));
    // The first read only: a later one that fails counts as loading too, and
    // would take the picker away with the place just picked in it.
    final picked = this.picked;
    if (picked == null && pin.isLoading && !pin.hasValue) {
      return const SizedBox(height: 56);
    }
    final cell = pin.value?.cell;
    String? start;
    if (cell != null && kind.isPinCell(cell)) {
      // An older, coarser pin starts at its centre and is saved finer.
      start = pinCellAt(cell);
    } else if (dog.homeSource != null && dog.approxGeohash != null) {
      start = pinCellAt(dog.approxGeohash!);
    }
    return LocationPicker(
      kind: kind,
      dogName: dog.name,
      initialAreaLabel: words.area,
      initialCity: words.city,
      initialCell: picked == null ? start : picked.cell,
      initialSource: picked?.placeSource,
      initialFound: picked?.found,
      initialByHand: picked?.wordsByHand ?? false,
      // Another kind takes the dog off the map.
      onMap: cell != null && kind == dog.kind,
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
  PickedLocation? _picked;
  // Seeded from the registrant's own answer only. A dog whose breed line comes
  // from the AI estimate opens this sheet with the field *empty*, so saving
  // doesn't silently convert a machine guess into the registrant's statement.
  late String? _breedLabel = widget.dog.breedLabel;
  late DogKind? _kind = widget.dog.kind;
  bool _saving = false;

  /// The place's name is being looked up for another kind; counted, so that an
  /// older answer never replaces a newer one.
  bool _rewording = false;
  int _rewordings = 0;

  /// Why the last Save failed, shown in the sheet itself: a snackbar sat
  /// behind it, under the 85% sheet (M5).
  String? _error;

  bool get _valid =>
      _placeReady &&
      !_rewording &&
      _name.trim().isNotEmpty &&
      runeLength(_name.trim()) <= kMaxNameLength &&
      runeLength(_notes.trim()) <= kMaxNotesLength;

  /// Something here isn't saved yet. Photos save by themselves.
  bool get _changed {
    final dog = widget.dog;
    return _name.trim() != dog.name.trim() ||
        _sex != dog.sex ||
        _ageBand != dog.ageBand ||
        _earNotch != dog.earNotch ||
        _collar != dog.collar ||
        !setEquals(_tags.toSet(), dog.temperamentTags.toSet()) ||
        _notes.trim() != (dog.notes ?? '').trim() ||
        _area.trim() != (dog.areaLabel ?? '').trim() ||
        _city.trim() != (dog.city ?? '').trim() ||
        _source != null ||
        _breedLabel != dog.breedLabel ||
        _kind != dog.kind;
  }

  /// Another kind: the place's words must fit it before anything is saved. A
  /// street dog on the map is named by its spot, a pet or a dog that comes off
  /// the map (another kind does that) only by its neighbourhood.
  Future<void> _setKind(DogKind? kind) async {
    final dog = widget.dog;
    final token = ++_rewordings;
    final saved = (
      area: (dog.areaLabel ?? '').trim(),
      city: (dog.city ?? '').trim(),
    );
    final picked = _picked;
    setState(() {
      _kind = kind;
      _rewording = false;
      if (picked?.found case final found?) {
        final onMap = kind == dog.kind &&
            ref.read(dogPinProvider(dog.id)).value != null;
        final words = found.words(exact: namesSpot(kind, onMap));
        _picked = picked!.withWords(words);
        _area = words.area;
        _city = words.city;
      } else if (picked == null) {
        _area = saved.area;
        _city = saved.city;
        // A pet's words are the neighbourhood already.
        _rewording = kind != dog.kind &&
            dog.kind != DogKind.pet &&
            saved.area.isNotEmpty;
      }
    });
    if (!_rewording) return;
    final namer = ref.read(placeNamerProvider);
    var words = saved;
    try {
      final pin = await ref
          .read(dogPinProvider(dog.id).future)
          .timeout(const Duration(seconds: 4));
      if (pin != null) {
        words = await widerWords(namer,
            cell: pin.cell,
            words: saved,
            searched: dog.placeSource == PlaceSource.typed);
      }
    } catch (_) {
      // Nobody knows whether it is on the map.
      words = await widerWords(namer, cell: null, words: saved);
    }
    if (!mounted || token != _rewordings) return;
    setState(() {
      _rewording = false;
      _area = words.area;
      _city = words.city;
    });
  }

  /// Under the kind: what happened to the place's words, if anything.
  String? get _newWords {
    if (_kind == widget.dog.kind || _picked != null) return null;
    if (_rewording) return 'Finding the neighbourhood’s name…';
    final area = _area.trim(), city = _city.trim();
    if (area == (widget.dog.areaLabel ?? '').trim()) return null;
    final words = [area, city].where((w) => w.isNotEmpty).join(', ');
    return words.isEmpty
        ? 'The place no longer has a name. You can give it one below.'
        : 'The place now reads “$words”.';
  }

  Future<void> _askThenClose() async {
    final drop = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard your changes?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            style:
                TextButton.styleFrom(foregroundColor: context.snout.redPencil),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if ((drop ?? false) && mounted) Navigator.of(context).pop();
  }

  Future<void> _save() async {
    // Only what changed: a dog that already has such a word can still get
    // its other details fixed, as on the server.
    final name = _name.trim(), notes = _notes.trim();
    if ((name != widget.dog.name && commentIsBlocked(name)) ||
        (notes != (widget.dog.notes ?? '') && commentIsBlocked(notes))) {
      Haptics.warning();
      setState(() => _error = kDogWordsMessage);
      return;
    }
    // Read before the await: the sheet can be swiped away while it saves, and
    // the page behind it and the map must still hear how it went.
    final app = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final dog = widget.dog;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await app.read(dogRepositoryProvider).updateDetails(
            dog.id,
            DogDetails(
              name: _name.trim(),
              sex: _sex,
              ageBand: _ageBand,
              earNotch: _earNotch,
              collar: _collar,
              temperamentTags: _tags,
              notes: _notes.trim().isEmpty ? null : _notes.trim(),
              areaLabel: _area.trim().isEmpty
                  ? null
                  : clampRunes(_area.trim(), kMaxPlaceLength),
              city: _city.trim().isEmpty
                  ? null
                  : clampRunes(_city.trim(), kMaxPlaceLength),
              breedLabel: _breedLabel,
              kind: _kind,
            ),
            place: _cell != null && _source != null
                ? HomePlace(cell: _cell!, source: _source!)
                : null,
          );
      // Re-render from persisted truth, not local optimism (AC4).
      app.invalidate(dogByIdProvider(dog.id));
      app.read(pinCacheProvider).changed(dog.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      final why = refusalOf(e)?.message;
      if (mounted) {
        Haptics.warning();
        setState(() {
          _saving = false;
          _error = why ??
              'Sorry, that didn’t save. Check your connection and try again.';
        });
      } else {
        messenger?.showSnackBar(SnackBar(
          content: Text('Your changes to ${dog.name} didn’t save. '
              '${why ?? 'Check your connection and try again.'}'),
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Kept for [_setKind]: the place's row is not built while it is scrolled
    // out of sight.
    ref.watch(dogPinProvider(widget.dog.id));
    return PopScope(
      // While it saves, closing is fine: the page behind it says how it went.
      canPop: _saving || !_changed,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_askThenClose());
      },
      child: ListView(
        controller: widget.scroll,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: Heading(Text('Edit ${widget.dog.name}',
                    style: theme.textTheme.titleLarge)),
              ),
              AsyncButton.filled(
                busy: _saving,
                onPressed: !_valid ? null : _save,
                child: const Text('Save'),
              ),
            ],
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Announced(Text(
                error,
                key: const Key('edit-error'),
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.error),
              )),
            ),
          const SizedBox(height: AppSpace.m),
          DogPhotoEditor(dog: widget.dog),
          const SizedBox(height: AppSpace.m),
          TextFormField(
            initialValue: _name,
            textCapitalization: TextCapitalization.words,
            inputFormatters: const [RuneLimitFormatter(kMaxNameLength)],
            decoration: InputDecoration(
              labelText: 'Name *',
              counterText: runeCounterText(_name, kMaxNameLength),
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
            onChanged: (v) => unawaited(_setKind(DogKind.parse(v))),
          ),
          if (_newWords case final words?) ...[
            const SizedBox(height: AppSpace.xs),
            Text(
              words,
              key: const Key('kind-place-words'),
              style: theme.textTheme.bodySmall?.copyWith(
                  color: context.snout.inkMuted, height: 1.4),
            ),
          ],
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
          Heading(Text('TEMPERAMENT',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: context.snout.inkMuted))),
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
          Heading(Text('WHERE ${widget.dog.name.toUpperCase()} LIVES',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: context.snout.inkMuted))),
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
              words: (area: _area, city: _city),
              picked: _picked,
              onChanged: (p) => setState(() {
                _rewordings++;
                _rewording = false;
                _picked = p;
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
            inputFormatters: const [RuneLimitFormatter(kMaxNotesLength)],
            maxLines: 3,
            decoration: InputDecoration(
              labelText: 'Notes',
              counterText: runeCounterText(_notes, kMaxNotesLength),
            ),
            onChanged: (v) => setState(() => _notes = v),
          ),
        ],
    ),
    );
  }
}
