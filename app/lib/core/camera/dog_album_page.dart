import 'dart:async';
import 'dart:typed_data';

import 'package:app_settings/app_settings.dart';
import 'package:camera/camera.dart' show ResolutionPreset;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/shell/presentation/main_shell.dart' show ShellTab;
import '../icons/phosphor_icons.dart';
import '../motion/haptics.dart';
import '../motion/springs.dart';
import '../theme/notebook_type.dart';
import '../theme/snout_tokens.dart';
import 'camera_session.dart';
import 'camera_shot.dart';
import 'dog_camera_page.dart';
import 'dog_library.dart';
import 'snout_camera.dart';

/// The album page's words (spec 3.3).
abstract final class AlbumWords {
  static const title = 'New dog';
  static const cancel = 'Cancel';
  static const dogPhotos = 'Recent photos with a dog';
  static const recentPhotos = 'Recent photos';
  static const allPhotos = 'All photos';
  static const manage = 'Manage';
  static const allowPhotos = 'Allow Photos';
}

/// The Add Dog opener (spec 3.3, Vortex's pick B): title "New dog", a grid
/// whose first tile is the live camera and the rest the library's recent photos
/// with a dog in them. Selected photos carry their order; Next at
/// [kMinDogPhotos].
class DogAlbumPage extends ConsumerStatefulWidget {
  const DogAlbumPage({
    required this.onNext,
    required this.onCancel,
    this.initial = const [],
    this.onChanged,
    super.key,
  });

  final List<CameraShot> initial;

  /// Next, with the selection in display order (`[0]` = KEY). The camera's own
  /// Next (from the live tile) lands here too, without a second tap.
  final ValueChanged<List<CameraShot>> onNext;
  final VoidCallback onCancel;

  /// After every add or remove (early upload, ADR-0045).
  final ValueChanged<List<CameraShot>>? onChanged;

  @override
  ConsumerState<DogAlbumPage> createState() => _DogAlbumPageState();
}

class _DogAlbumPageState extends ConsumerState<DogAlbumPage> {
  /// The selection, in order (`[0]` = KEY).
  late List<CameraShot> _shots = List.of(widget.initial);

  /// Photos that are not library tiles (camera shots, system-picker picks):
  /// they keep a tile of their own so a deselect can be undone.
  late final List<CameraShot> _extras = List.of(widget.initial);

  /// Library tile id → its loaded photo, while selected.
  final Map<String, CameraShot> _picked = {};
  final Set<String> _loading = {};

  LibraryAccess? _access;

  /// Null until the library has answered: placeholder tiles meanwhile.
  List<LibraryPhoto>? _photos;
  bool _asked = false;
  AppLifecycleListener? _lifecycle;
  final GlobalKey<LiveCameraTileState> _live = GlobalKey();

  DogLibrary get _library => ref.read(dogLibraryProvider);

  bool get _full => _shots.length >= kMaxDogPhotos;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh(ask: true));
    // Back from Settings (Allow Photos): look again, but only if access
    // changed; any other app switch keeps the grid as it is.
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_refresh(onlyIfChanged: true)),
    );
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  /// Each look at the library; an older one's answers are dropped.
  int _look = 0;

  Future<void> _refresh({bool ask = false, bool onlyIfChanged = false}) async {
    var access = await _library.status();
    if (onlyIfChanged && access == _access) return;
    // Ask once, when the page first opens (spec 3.3).
    if (ask && !_asked && access == LibraryAccess.notDetermined) {
      _asked = true;
      access = await _library.request();
    }
    final look = ++_look;
    if (!mounted) return;
    setState(() => _access = access);
    // Thumbnails first, at once; Vision's dog flags follow (review r1 #1).
    final photos = access.canRead ? await _library.recent() : const <LibraryPhoto>[];
    if (!mounted || look != _look) return;
    setState(() => _photos = photos);
    final unchecked = [for (final p in photos) if (p.dog == null) p.id];
    if (unchecked.isEmpty) return;
    final flags = await _library.dogFlags(unchecked);
    if (!mounted || look != _look || flags.isEmpty) return;
    setState(() {
      _photos = [
        for (final p in _photos ?? const <LibraryPhoto>[])
          flags.containsKey(p.id) ? p.withDog(flags[p.id]) : p,
      ];
    });
  }

  // ---- Selection ------------------------------------------------------------

  void _set(List<CameraShot> shots) {
    setState(() => _shots = shots);
    widget.onChanged?.call(List.unmodifiable(shots));
  }

  void _toggleExtra(CameraShot shot) {
    if (_shots.contains(shot)) {
      Haptics.selection();
      _set([..._shots]..remove(shot));
    } else if (_full) {
      Haptics.warning();
    } else {
      Haptics.selection();
      _set([..._shots, shot]);
    }
  }

  Future<void> _toggleLibrary(LibraryPhoto photo) async {
    final had = _picked[photo.id];
    if (had != null) {
      Haptics.selection();
      _picked.remove(photo.id);
      _set([..._shots]..remove(had));
      return;
    }
    if (_loading.contains(photo.id)) return;
    if (_full) {
      Haptics.warning();
      return;
    }
    Haptics.selection();
    setState(() => _loading.add(photo.id));
    final shot = await _library.load(photo.id);
    if (!mounted) return;
    setState(() => _loading.remove(photo.id));
    if (shot == null) {
      // iCloud could not hand it over, or it is not a photo we can read.
      Haptics.error();
      return;
    }
    if (_full) return; // filled while this one loaded
    _picked[photo.id] = shot;
    _set([..._shots, shot]);
  }

  /// The system picker: photos the dog filter missed, or all photos when the
  /// library can't be listed (denied, Android).
  Future<void> _chooseMore() async {
    if (_full) {
      Haptics.warning();
      return;
    }
    await for (final shot in _library.pick(kMaxDogPhotos - _shots.length)) {
      if (!mounted || _full) break;
      setState(() => _extras.add(shot));
      _set([..._shots, shot]);
    }
  }

  Future<void> _openCamera() async {
    Haptics.light();
    _live.currentState?.releaseForCover();
    final (:shots, :next) =
        await openDogCamera(context, initial: _shots, onChanged: widget.onChanged);
    if (!mounted) return;
    _live.currentState?.resyncCover();
    // Back keeps the camera's photos here (the upload already has them);
    // the camera's Next is this page's Next too.
    setState(() {
      for (final s in shots) {
        if (!_extras.contains(s) && !_picked.containsValue(s)) _extras.add(s);
      }
      _picked.removeWhere((_, s) => !shots.contains(s));
      _shots = shots;
    });
    if (next) widget.onNext(List.unmodifiable(shots));
  }

  bool get _holdsNewPhotos => _shots.any((s) => !widget.initial.contains(s));

  Future<void> _cancel() async {
    if (_holdsNewPhotos && !await confirmDiscardDog(context)) return;
    if (mounted) widget.onCancel();
  }

  void _next() {
    if (_shots.length < kMinDogPhotos) return;
    Haptics.light();
    widget.onNext(List.unmodifiable(_shots));
  }

  // ---- Build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final enough = _shots.length >= kMinDogPhotos;
    return PopScope(
      canPop: !_holdsNewPhotos,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_cancel());
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leadingWidth: 96,
          leading: TextButton(
            onPressed: _cancel,
            child: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(AlbumWords.cancel),
            ),
          ),
          centerTitle: true,
          title: Text(AlbumWords.title, style: notebookNavTitle(t)),
          actions: [
            Semantics(
              hint: enough ? null : CameraWords.tooFew(_shots.length),
              child: TextButton(
                // Dimmed below two photos, but a tap says what's missing.
                onPressed: enough ? _next : () => showTooFewPhotos(context, _shots.length),
                style: enough ? null : TextButton.styleFrom(foregroundColor: t.inkMuted),
                child: Text(
                  _shots.isEmpty ? CameraWords.next : '${CameraWords.next} (${_shots.length})',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: _body(),
      ),
    );
  }

  Widget _body() {
    final access = _access;
    final live = LiveCameraTile(key: _live, onTap: _openCamera);
    if (access == null) {
      // Still asking: the camera is already usable.
      return _grid(live: live, caption: null, photos: const []);
    }
    if (access == LibraryAccess.denied || access == LibraryAccess.restricted) {
      return _noLibrary(live, allowPhotos: access == LibraryAccess.denied);
    }
    if (access == LibraryAccess.unsupported) return _noLibrary(live, allowPhotos: false);

    final photos = _photos;
    final dogs = [for (final p in photos ?? const <LibraryPhoto>[]) if (p.dog ?? false) p];
    // No dog photos (yet): the newest photos instead (spec 3.3). Dogs found
    // later take their place.
    return _grid(
      live: live,
      caption: dogs.isNotEmpty ? AlbumWords.dogPhotos : AlbumWords.recentPhotos,
      photos: dogs.isNotEmpty ? dogs : photos ?? const [],
      placeholders: photos == null ? 8 : 0,
      limited: access == LibraryAccess.limited,
    );
  }

  Widget _grid({
    required Widget live,
    required String? caption,
    required List<LibraryPhoto> photos,
    int placeholders = 0,
    bool limited = false,
  }) {
    final t = context.snout;
    final mono = Theme.of(context).textTheme.labelMedium ?? const TextStyle();
    return CustomScrollView(
      slivers: [
        if (caption != null)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, limited ? 4 : 12, limited ? 8 : 16, limited ? 0 : 8),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  Expanded(child: Text(caption, style: mono.copyWith(color: t.inkMuted))),
                  if (limited)
                    TextButton(
                      onPressed: () async {
                        if (await _library.manage()) await _refresh();
                      },
                      child: const Text(AlbumWords.manage),
                    ),
                ],
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              childAspectRatio: 3 / 4,
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
            ),
            delegate: SliverChildListDelegate([
              live,
              for (final (i, shot) in _extras.indexed)
                _PhotoTile(
                  thumb: shot.bytes,
                  label: 'Photo ${i + 1}',
                  number: _numberOf(shot),
                  onTap: () => _toggleExtra(shot),
                ),
              for (final (i, p) in photos.indexed)
                _PhotoTile(
                  key: ValueKey('library:${p.id}'),
                  thumb: p.thumb,
                  label: '${(p.dog ?? false) ? 'Dog photo' : 'Photo'} '
                      '${_extras.length + i + 1}',
                  number: _picked[p.id] == null ? null : _numberOf(_picked[p.id]!),
                  loading: _loading.contains(p.id),
                  onTap: () => unawaited(_toggleLibrary(p)),
                ),
              for (var i = 0; i < placeholders; i++)
                ColoredBox(key: ValueKey('placeholder:$i'), color: t.skeleton),
              _AllPhotosTile(onTap: _chooseMore),
            ]),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  /// Denied, restricted or Android: the live tile fills the grid, with the
  /// way to Settings and the system picker under it.
  Widget _noLibrary(Widget live, {required bool allowPhotos}) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        AspectRatio(aspectRatio: 3 / 4, child: live),
        if (_extras.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: GridView.count(
              crossAxisCount: 3,
              childAspectRatio: 3 / 4,
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final (i, shot) in _extras.indexed)
                  _PhotoTile(
                    thumb: shot.bytes,
                    label: 'Photo ${i + 1}',
                    number: _numberOf(shot),
                    onTap: () => _toggleExtra(shot),
                  ),
              ],
            ),
          ),
        if (allowPhotos)
          _Row(
            action: AlbumWords.allowPhotos,
            onPressed: () => unawaited(AppSettings.openAppSettings()),
          ),
        _Row(action: CameraWords.choosePhoto, onPressed: _chooseMore),
      ],
    );
  }

  int? _numberOf(CameraShot shot) {
    final i = _shots.indexOf(shot);
    return i < 0 ? null : i + 1;
  }
}

/// The grid's first tile: the live camera, small, with a "Dog" chip when one
/// is in frame. Tap opens the full camera.
class LiveCameraTile extends StatefulWidget {
  const LiveCameraTile({required this.onTap, this.shellTab = ShellTab.addDog, super.key});

  final VoidCallback onTap;

  /// The tab the album sits in (ignored outside the shell).
  final int shellTab;

  @override
  State<LiveCameraTile> createState() => LiveCameraTileState();
}

class LiveCameraTileState extends State<LiveCameraTile>
    with WidgetsBindingObserver, CameraGateBinding<LiveCameraTile> {
  @override
  final CameraSession session = CameraSession(preset: ResolutionPreset.medium);

  @override
  int? get shellTab => widget.shellTab;

  @override
  void initState() {
    super.initState();
    session.addListener(_changed);
  }

  @override
  void dispose() {
    session.removeListener(_changed);
    session.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final controller = session.controller;
    return Semantics(
      button: true,
      label: 'Open the camera',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: ColoredBox(
          color: const Color(0xFF0A0C10),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (controller != null && controller.value.isInitialized)
                IgnorePointer(child: CameraCoverPreview(controller: controller))
              else
                Center(
                  child: Icon(PhosphorIcons.camera(), size: 28, color: t.camInk.withValues(alpha: 0.7)),
                ),
              if (session.dogInFrame ?? false)
                const Positioned(
                  top: 6,
                  left: 6,
                  child: LiveDogChip(dogInFrame: true, compact: true),
                ),
              const Positioned(
                left: 0,
                right: 0,
                bottom: 10,
                child: Center(child: IgnorePointer(child: _TileShutter())),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The live tile's shutter mark: a smaller copy of the camera's (52 pt).
class _TileShutter extends StatelessWidget {
  const _TileShutter();

  @override
  Widget build(BuildContext context) {
    final ink = context.snout.camInk;
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ink, width: 3.5)),
      alignment: Alignment.center,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(shape: BoxShape.circle, color: ink),
      ),
    );
  }
}

/// A photo in the grid: a numbered yellow badge when selected.
class _PhotoTile extends StatelessWidget {
  const _PhotoTile({
    required this.thumb,
    required this.label,
    required this.number,
    required this.onTap,
    this.loading = false,
    super.key,
  });

  final Uint8List thumb;
  final String label;
  final int? number;
  final VoidCallback onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final selected = number != null;
    return LayoutBuilder(builder: (context, box) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      return Semantics(
        button: true,
        selected: selected,
        label: selected ? '$label, picked as photo $number' : label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.memory(
                thumb,
                fit: BoxFit.cover,
                cacheWidth: (box.maxWidth * dpr).round(),
                gaplessPlayback: true,
              ),
              AnimatedOpacity(
                opacity: selected ? 1 : 0,
                duration: AppMotion.durationOf(context, AppSprings.quick),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0x260A0C10),
                    border: Border.all(color: t.highlighter, width: 3),
                  ),
                ),
              ),
              Positioned(
                top: 6,
                right: 6,
                child: AnimatedScale(
                  scale: selected ? 1 : 0.9,
                  duration: AppMotion.durationOf(context, AppSprings.bouncy),
                  curve: AppMotion.curveOf(context, AppSprings.bouncy),
                  child: Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected ? t.highlighter : const Color(0x400A0C10),
                      border: Border.all(color: selected ? t.highlighter : t.camInk, width: 1.5),
                    ),
                    child: selected
                        ? Text(
                            '$number',
                            style: (Theme.of(context).textTheme.labelMedium ?? const TextStyle())
                                .copyWith(color: t.onHighlighter, fontSize: 12, letterSpacing: 0),
                          )
                        : null,
                  ),
                ),
              ),
              if (loading)
                const ColoredBox(
                  color: Color(0x660A0C10),
                  child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
                ),
            ],
          ),
        ),
      );
    });
  }
}

/// The grid's last tile: the system picker, for the photos the dog filter
/// missed.
class _AllPhotosTile extends StatelessWidget {
  const _AllPhotosTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Semantics(
      button: true,
      label: AlbumWords.allPhotos,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ColoredBox(
          color: t.skeleton,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(PhosphorIcons.images(), size: 26, color: t.inkMuted),
                  const SizedBox(height: 6),
                  ExcludeSemantics(
                    child: Text(
                      AlbumWords.allPhotos,
                      style: (Theme.of(context).textTheme.labelMedium ?? const TextStyle()).copyWith(color: t.inkMuted),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One action on a line of its own, at the end (Allow Photos, Choose a
/// photo).
class _Row extends StatelessWidget {
  const _Row({required this.action, required this.onPressed});

  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
      child: Align(
        alignment: Alignment.centerRight,
        child: TextButton(onPressed: onPressed, child: Text(action)),
      ),
    );
  }
}
