part of 'scan_result_view.dart';

/// "Which dog?" (ADR-0038; round 8, spec 3.2): the dogs that live around the
/// scan, nearest first, and "New dog". A tap on a dog is the pick: it is saved
/// and revealed with its points, and "Not {name}?" takes it back for ten
/// minutes. "New dog" starts Add dog with this photo. Nothing the AI computes
/// is shown unless [kAiMatching] is on. What a pick keeps is told in Settings,
/// under About > Scans (Vortex, 2026-12-05), not on the pick.
///
/// The pick and its reveal are one route that swaps state (G2): the reveal's
/// photo grows into place instead of flying across routes.
class _PickView extends ConsumerStatefulWidget {
  const _PickView({
    super.key,
    required this.photo,
    required this.round,
    required this.onReset,
    this.takenAt,
    this.onConfirmPick,
    this.onChoosePlace,
  });

  final Uint8List photo;

  /// When the camera took [photo], for "New dog": a scan tried again much
  /// later is not a dog here now. Null for a gallery photo.
  final DateTime? takenAt;
  final PickRound round;
  final VoidCallback onReset;

  /// Counts a saved pick (`POST /v1/meets`). Null for a gallery photo: it
  /// counts nothing.
  final Future<PickAnswer> Function(String dogId, String? scanId)? onConfirmPick;

  /// Scans the photo again at a spot the person puts on the map: offered when
  /// nobody knows where the dog was.
  final VoidCallback? onChoosePlace;

  @override
  ConsumerState<_PickView> createState() => _PickViewState();
}

/// The vaguest fix a new dog's pin may start at (as on the map's "here").
const _finePlaceMetres = 100.0;

/// How long "New dog" waits for the server before going on.
const _noneTimeout = Duration(seconds: 8);

/// How long a saved pick waits for its meet before the reveal.
const kMeetTimeout = Duration(seconds: 10);

/// How long saving a pick may take before the person is told it is slow
/// (H7). The save goes on: dropping it would leave a pick that lands later
/// without its meet, and a second tap on another dog would meet "already
/// saved".
const kPickSlow = Duration(seconds: 10);
const _slowNote = 'Still saving. Check your connection.';

/// "Not {name}?" takes a pick back on the server (`POST /v1/meets/undo`):
/// true when it was taken back. Tests swap it.
final undoPickProvider = Provider<Future<bool> Function(String scanId)>(
    (ref) => ref.watch(aiClientProvider).undoPick);

class _PickViewState extends ConsumerState<_PickView> {
  static const _none = -1;

  /// The dog being saved, while it is: its tile shows a spinner.
  String? _saving;
  bool _busy = false;

  /// Why the last try did not work, in red pencil.
  String? _problem;

  /// The round as offered now: a dog that is gone drops out of it.
  late PickRound _round = widget.round;

  /// Over the scan limit, in the service's words: said before the pick, which
  /// won't count, and again after it.
  String? _limited;

  @override
  void initState() {
    super.initState();
    widget.round.ticketLater?.then<void>((_) {}, onError: (Object e) {
      if (e is! ScanLimitException || !mounted) return;
      setState(() {
        _limited = e.message;
        if (_answer == null && !_busy) {
          _problem = 'This scan won’t count. ${e.message}';
        }
      });
    }).ignore();
  }

  /// The answer, once given: [_none] or an index.
  int? _answer;
  bool _recorded = false;

  /// A none-of-these record still on its way.
  bool _sendingNone = false;
  bool _quotaUsed = false;

  /// The name sheet is up for a pick.
  bool _naming = false;

  /// Counts picks and undos, so a late meet answer is only taken by the
  /// pick that asked for it.
  int _pickCount = 0;

  /// The pick was made but could not be kept: no receipt to keep it under,
  /// or the server's view of the area didn't have the dog yet.
  bool _notSaved = false;

  /// The receipt the pick was saved under.
  String? _scanId;

  /// The same pick was saved on an earlier try: its points were counted then.
  bool _savedBefore = false;

  /// The meet's answer came back (with points or without).
  bool _met = false;
  MeetSlip? _meet;

  List<Dog> get _options => _round.options;

  /// Signed in, a real name first (R12); then saved, counted and revealed.
  Future<void> _pick(int index) async {
    if (_busy) return;
    ref.read(scanControllerProvider.notifier).answered();
    final dog = _options[index];
    // One name sheet, one pick: a second tap while the sheet is up sent a
    // second pick once the name was saved (L5).
    if (_naming) return;
    if (ref.read(currentUserProvider) != null) {
      _naming = true;
      final bool named;
      try {
        named = await ensureDisplayName(context, ref);
      } finally {
        _naming = false;
      }
      if (!named) return;
    }
    if (!mounted || _busy) return;
    Haptics.medium();
    final me = ref.read(currentUserProvider);
    setState(() {
      _busy = true;
      _saving = dog.id;
      _problem = null;
    });
    final slow = Timer(kPickSlow, () {
      if (mounted && _saving == dog.id) setState(() => _problem = _slowNote);
    });
    try {
      await _save(dog, index, me);
    } finally {
      slow.cancel();
      if (mounted && _problem == _slowNote) setState(() => _problem = null);
    }
  }

  Future<void> _save(Dog dog, int index, AppUser? me) async {
    final ticket = await _round.ticket();
    if (!mounted) return;
    if (me == null || ticket == null) {
      // Nothing to record it under: show the answer, no points.
      final canKeep =
          _round.offer.ticket != null || _round.ticketLater != null;
      setState(() {
        _busy = false;
        _saving = null;
        _notSaved = me != null && canKeep;
        _answer = index;
      });
      Haptics.success();
      return;
    }
    try {
      final trainingOk =
          ref.read(trainingChoiceProvider.notifier).allows(me.uid);
      final repo = ref.read(confirmationRepositoryProvider);
      try {
        await repo.pick(
            uid: me.uid,
            dog: dog,
            round: _round,
            ticket: ticket,
            trainingOk: trainingOk);
        _recorded = true;
        _scanId = ticket.scanId;
      } on FirebaseException catch (e) {
        if (kAiMatching || e.code != 'permission-denied') rethrow;
        // The service's view of the area can be a few minutes behind the
        // phone's: a dog just added or moved isn't in the receipt yet. Still
        // the person's answer, only not kept.
        await _checkStillThere(dog);
        if (!_options.any((d) => d.id == dog.id)) return;
        _notSaved = true;
      } on sb.PostgrestException catch (e) {
        // submit_pick's own refusals (H6).
        if (!kAiMatching &&
            e.code == '42501' &&
            e.message.contains('not offered')) {
          // As above: the service's view of the area is behind the phone's.
          await _checkStillThere(dog);
          if (!_options.any((d) => d.id == dog.id)) return;
          _notSaved = true;
        } else {
          final refusal = refusalOf(e);
          if (refusal == null) rethrow;
          // A dog deleted since the scan drops out of the grid.
          if (e.code == '23503') await _checkStillThere(dog);
          if (!_options.any((d) => d.id == dog.id)) return;
          _problem = refusal.message;
          Haptics.error();
          return;
        }
      } on QuotaUsedUp {
        _quotaUsed = true;
      } on AlreadyPicked catch (e) {
        if (e.dogId != dog.id) {
          _problem = _alreadySaved(e.dogId);
          return;
        }
        // The same dog, saved on an earlier try.
        _recorded = true;
        _savedBefore = true;
        _scanId = ticket.scanId;
      }
      if (_recorded && mounted) await _confirmMeet(dog.id);
      _answer = _options.indexWhere((d) => d.id == dog.id);
      Haptics.success();
    } on Object {
      _problem = 'Couldn’t save that. Try again.';
      Haptics.error();
      if (mounted) await _checkStillThere(dog);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _saving = null;
        });
      }
    }
  }

  String _alreadySaved(String? dogId) {
    if (dogId == null) return 'This scan is already saved as a new dog.';
    final name =
        _options.where((d) => d.id == dogId).map((d) => d.name).firstOrNull;
    return name == null
        ? 'This scan is already saved as another dog.'
        : 'This scan is already saved as $name.';
  }

  /// The pick is saved by now: a meet that fails costs only the points, and
  /// one that takes long is shown when it comes.
  Future<void> _confirmMeet(String dogId) async {
    final confirm = widget.onConfirmPick;
    if (confirm == null) return;
    void take(PickAnswer a) {
      _meet = a.meet;
      _met = true;
    }

    final pick = ++_pickCount;
    try {
      final answer = confirm(dogId, _scanId);
      try {
        take(await answer.timeout(kMeetTimeout));
      } on TimeoutException {
        answer.then((a) {
          // Only while this pick is still the one shown: after "Not {name}?"
          // and a new pick, a late answer belongs to the old one (L6).
          if (mounted && _scanId != null && pick == _pickCount) {
            setState(() => take(a));
          }
        }).ignore();
      }
    } on Object {
      _meet = null;
    }
  }

  /// "Not {name}?": back to the grid with the pick, its meet and its points
  /// taken back, so the right dog can be picked.
  Future<void> _undo() async {
    final scanId = _scanId;
    if (scanId == null || _busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final undone = await ref.read(undoPickProvider)(scanId);
      if (!mounted) return;
      if (!undone) {
        _problem = 'This pick can’t be changed any more.';
        return;
      }
      Haptics.light();
      _pickCount++;
      _answer = null;
      _recorded = false;
      _scanId = null;
      _quotaUsed = false;
      _notSaved = false;
      _savedBefore = false;
      _met = false;
      _meet = null;
    } on Object {
      _problem = 'Couldn’t reach Snoutbook. Try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// After a pick that was refused: the dog may be gone, or someone else's by
  /// now. Says so and offers what is true.
  Future<void> _checkStillThere(Dog dog) async {
    final Dog? now;
    try {
      now = await ref
          .read(dogRepositoryProvider)
          .getDog(dog.id)
          .timeout(_noneTimeout);
    } on Object {
      return;
    }
    if (!mounted) return;
    if (now != null && isPickable(now)) {
      final fresh = now;
      _round = _round.withOptions(
          [for (final d in _options) d.id == dog.id ? fresh : d]);
      return;
    }
    _round =
        _round.withOptions([for (final d in _options) if (d.id != dog.id) d]);
    _problem = '${dog.name} is no longer on Snoutbook.';
  }

  /// Best effort: a person with a new dog is never held up by the record.
  Future<void> _recordNone() async {
    final me = ref.read(currentUserProvider);
    if (me == null || _recorded || _sendingNone) return;
    _sendingNone = true;
    final ticket = await _round.ticket(wait: _noneTimeout);
    if (ticket == null) {
      _sendingNone = false;
      return;
    }
    final sent = ref
        .read(confirmationRepositoryProvider)
        .pick(uid: me.uid, dog: null, round: _round, ticket: ticket);
    try {
      await sent.timeout(_noneTimeout);
      _recorded = true;
      _scanId = ticket.scanId;
      _sendingNone = false;
    } on TimeoutException {
      // Nothing queues it (Supabase has no offline queue): it counts only if
      // the request still lands. Add dog gets the scan id either way, and the
      // link to the new dog is refused if the record never arrived (M11).
      _scanId = ticket.scanId;
      // Still on its way: a second Add dog doesn't send it again.
      sent.then((_) {
        _sendingNone = false;
        if (mounted && _scanId == ticket.scanId) setState(() => _recorded = true);
      }, onError: (Object _) {
        _sendingNone = false;
      }).ignore();
    } on Object {
      _recorded = false;
      _sendingNone = false;
    }
  }

  Future<void> _addDog() async {
    if (_busy) return;
    ref.read(scanControllerProvider.notifier).answered();
    if (ref.exists(registerWizardProvider)) {
      final draft = ref.read(registerWizardProvider);
      if (draft.bodyPhotos.isNotEmpty || draft.name.trim().isNotEmpty) {
        final replace = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: const Text('Start a new dog?'),
            content: const Text(
                'You were already adding a dog. Starting this one clears it.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Keep it'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Start this one'),
              ),
            ],
          ),
        );
        if (replace != true) return;
      }
    }
    if (!mounted) return;
    // Adding it is the answer "none of these".
    if (_answer == null) {
      setState(() => _busy = true);
      await _recordNone();
      if (!mounted) return;
      setState(() {
        _busy = false;
        // Back from Add dog, this scan is the new dog.
        if (_options.isNotEmpty) _answer = _none;
      });
    }
    final place = _round.place;
    // A pin says "within about 40 m": a vaguer fix than a street may not set
    // one, and the form asks instead.
    final fine =
        place != null && place.accuracyMetres <= _finePlaceMetres ? place : null;
    ref.read(addDogPrefillProvider.notifier).set(AddDogPrefill(
      photo: widget.photo,
      cell: fine == null
          ? null
          : encodeGeohash(fine.lat, fine.lon, precision: kPinPrecision),
      source: fine == null
          ? null
          : fine.fromPhone
              ? HomeSource.here
              : HomeSource.pin,
      scanId: _scanId,
      takenAt: widget.takenAt,
    ));
    unawaited(context.push('/register'));
  }

  @override
  Widget build(BuildContext context) {
    // Kept alive here: a bare read in _pick would find auth still loading.
    ref.watch(currentUserProvider);
    // The Settings > Scans choice is read from storage only once something
    // watches it; unread, it counts as off and a first pick would never teach.
    ref.watch(trainingChoiceProvider);
    final answer = _answer;
    if (answer == _none || (answer == null && _options.isEmpty)) {
      return _newDog(context);
    }
    return answer == null ? _choose(context) : _reveal(context, _options[answer]);
  }

  Widget _choose(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final count = _options.length + 1;
    final list = ListView(
      padding: const EdgeInsets.only(bottom: AppSpace.l),
      children: [
        _PhotoHeader(photo: widget.photo),
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.l, AppSpace.m, AppSpace.l, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Said(
                'Which dog?',
                child: Text('Which dog?', style: theme.textTheme.headlineLarge),
              ),
              // Before the dogs: "New dog" for one who has a page makes a
              // second one.
              if (_round.someUnread)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.xs),
                  child: NotLoaded(
                    'We couldn’t load all the dogs around here, so this one '
                    'may be missing.',
                    retryKey: const Key('pick-retry'),
                    // Off while a pick is on its way: the page it lands on
                    // must still be there.
                    onRetry: _busy
                        ? null
                        : ref.read(scanControllerProvider.notifier).readAreaAgain,
                  ),
                )
              else
                const SizedBox(height: AppSpace.m),
              for (var i = 0; i < count; i += 2) ...[
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _cell(i)),
                      const SizedBox(width: AppSpace.s),
                      Expanded(
                        child: i + 1 < count
                            ? _cell(i + 1)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpace.s),
              ],
              const SizedBox(height: AppSpace.xs),
              TextButton(
                // Never held by a pick that hangs (H7). A pick already sent
                // may still land: it was the person's answer.
                onPressed: widget.onReset,
                child: const Text('Scan again'),
              ),
            ],
          ),
        ),
      ],
    );
    // Under the list and always on the screen: at its end, below six dogs,
    // nobody saw it. The dogs stay where they are.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: list),
        if (_problem case final problem?) ...[
          const PencilSeparator(seed: 'pick-problem'),
          Padding(
            // The menu's Scan button stands above the menu's edge.
            padding: const EdgeInsets.fromLTRB(
                AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.l),
            child: _Problem(
              problem,
              style:
                  theme.textTheme.bodySmall?.copyWith(color: t.redPencil),
            ),
          ),
        ],
      ],
    );
  }

  /// Tile [i] of the grid, rising in 30 ms after the one before (spec 3.2);
  /// the last one is "New dog".
  Widget _cell(int i) {
    final isNew = i == _options.length;
    final dog = isNew ? null : _options[i];
    return Entrance.rise(
      key: ValueKey(dog?.id ?? 'new-dog'),
      delay: Duration(milliseconds: 30 * i),
      child: dog == null
          ? _PickTile(
              dashed: true,
              semanticLabel: 'New dog',
              onTap: _busy
                  ? null
                  : () {
                      Haptics.medium();
                      unawaited(_addDog());
                    },
              child: const _NewDogFace(),
            )
          : _PickTile(
              semanticLabel: dog.name,
              onTap: _busy ? null : () => unawaited(_pick(i)),
              child: _DogFace(
                dog: dog,
                metres: _round.metres[dog.id],
                saving: _saving == dog.id,
              ),
            ),
    );
  }

  Widget _reveal(BuildContext context, Dog dog) {
    final t = context.snout;
    final theme = Theme.of(context);
    final offer = _round.offer;
    final same = offer.topDogId == dog.id;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: t.inkMuted);
    final meet = _meet;
    // Counted before: a meet with nothing in it, the same pick from an earlier
    // try, or no picks left today (S5).
    final counted = _quotaUsed || (_recorded && (_savedBefore || _met));
    return _Reveal(
      builder: (context, beat) => ListView(
        padding: const EdgeInsets.only(bottom: AppSpace.l),
        children: [
          _GrowIn(
            child: _PhotoHeader(
              photo: widget.photo,
              badge: Transform.scale(
                scale: beat.badge,
                child: _DogBadge(dog: dog),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.l, AppSpace.s, AppSpace.l, 0),
            child: _Said(
              dog.name,
              child: Text(dog.name, style: theme.textTheme.displayLarge),
            ),
          ),
          _Body(
            beat: beat,
            children: [
              if (kAiMatching && offer.topDogId != null) ...[
                Text(
                  same
                      ? 'Snoutbook thought so too'
                      : 'Snoutbook guessed ${_round.topName ?? 'another dog'}',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(color: same ? t.greenInk : t.ink),
                ),
                const SizedBox(height: AppSpace.xs),
              ],
              if (meet != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: PointsPop(
                    key: const Key('pick-points'),
                    points: meet.points,
                    haptic: false,
                  ),
                )
              else if (counted)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: PointsPop(
                    key: const Key('pick-points'),
                    // The day's picks are used up: nothing was counted
                    // before, so "Already counted" was wrong (L7).
                    label: _quotaUsed ? 'No more points today' : 'Already counted',
                    haptic: false,
                  ),
                ),
              if (_notSaved) ...[
                const SizedBox(height: AppSpace.xs),
                _Problem(
                  'We couldn’t keep this pick, so it doesn’t count. '
                  '${_limited ?? 'Try scanning again in a few minutes.'}',
                  style: muted,
                ),
              ],
              if (_problem case final problem?) ...[
                const SizedBox(height: AppSpace.xs),
                _Problem(
                  problem,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: t.redPencil),
                ),
              ],
              const SizedBox(height: AppSpace.l),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _ActionTile(
                        icon: PhosphorIcons.dog(),
                        label: 'Open page',
                        filled: true,
                        onTap: () => context.push('/dog/${dog.id}'),
                      ),
                    ),
                    const SizedBox(width: AppSpace.s),
                    Expanded(
                      child: _ActionTile(
                        icon: PhosphorIcons.pencilSimple(),
                        label: 'Comment',
                        onTap: () => showScanComments(context, dog),
                      ),
                    ),
                    const SizedBox(width: AppSpace.s),
                    Expanded(
                      child: _ActionTile(
                        icon: PhosphorIcons.arrowClockwise(),
                        label: 'Scan again',
                        onTap: widget.onReset,
                      ),
                    ),
                  ],
                ),
              ),
              if (_recorded && _scanId != null) ...[
                const SizedBox(height: AppSpace.s),
                Center(
                  child: TextButton(
                    key: const Key('pick-undo'),
                    onPressed: _busy ? null : _undo,
                    child: Text('Not ${dog.name}?'),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// A new dog, or nobody on file near here.
  Widget _newDog(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final picked = _answer == _none;
    final unsure = !picked && !_round.nobodyHere;
    final name = _round.topName;
    final noPlace = !picked && !kAiMatching && _round.place?.isExact != true;
    return _Reveal(
      builder: (context, beat) => ListView(
        padding: const EdgeInsets.only(bottom: AppSpace.l),
        children: [
          _PhotoHeader(
            photo: widget.photo,
            badge: Transform.scale(
              scale: beat.badge,
              child: const _UnknownBadge(),
            ),
          ),
          _Body(
            beat: beat,
            children: [
              Semantics(
                container: true,
                header: true,
                liveRegion: true,
                child: Text(
                  picked
                      ? 'A dog we don’t know yet'
                      : noPlace
                          ? 'Where did you see this dog?'
                          : unsure
                              ? 'No dogs we can show here'
                              : 'No dogs on file here',
                  style: theme.textTheme.headlineMedium,
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              if (_problem case final problem?) ...[
                _Problem(
                  problem,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: t.redPencil),
                ),
                const SizedBox(height: AppSpace.xs),
              ],
              if (picked && kAiMatching) ...[
                Text(
                  name == null
                      ? 'Snoutbook had no guess either.'
                      : 'Snoutbook’s closest was $name.',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpace.xs),
              ],
              Text(
                noPlace
                    ? 'We show the dogs that live where you saw this one. '
                        'Turn on location, or put the spot on the map.'
                    : unsure
                    ? 'Some dogs may be registered around here that we can’t '
                        'show. Scan again, or register this dog if you’re '
                        'sure they’re new.'
                    : 'Register this dog so people nearby can name them '
                        'next time. Your photo is already added.',
                style:
                    theme.textTheme.bodyMedium?.copyWith(color: t.inkMuted),
              ),
              const SizedBox(height: AppSpace.m),
              if (noPlace && widget.onChoosePlace != null) ...[
                FilledButton.icon(
                  onPressed: _busy ? null : widget.onChoosePlace,
                  icon: Icon(PhosphorIcons.mapPin()),
                  label: const Text('Put the spot on the map'),
                ),
                const SizedBox(height: AppSpace.s),
              ],
              (noPlace && widget.onChoosePlace != null
                  ? OutlinedButton.icon
                  : FilledButton.icon)(
                onPressed: _busy ? null : _addDog,
                icon: Icon(PhosphorIcons.heart()),
                label: const Text('Register this dog'),
              ),
              const SizedBox(height: AppSpace.s),
              _scanAgainButton(widget.onReset),
            ],
          ),
        ],
      ),
    );
  }
}

/// "120 M", "1.2 KM", "12 KM": how far the dog's pin is. Pins are cells, so
/// under a kilometre it is rounded to 10 m and never says 0.
String distanceTag(double metres) {
  if (metres < 1000) return '${math.max(10, (metres / 10).round() * 10)} M';
  final km = metres / 1000;
  return km < 10 ? '${km.toStringAsFixed(1)} KM' : '${km.round()} KM';
}

/// Why a pick didn't go through, said when it appears.
class _Problem extends StatelessWidget {
  const _Problem(this.words, {this.style});

  final String words;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        liveRegion: true,
        child: Text(words, style: style),
      );
}

/// One choice in the grid: a tap is the pick. It gives a little under the
/// finger (0.97) on the snappy spring; a still scale under Reduce Motion.
class _PickTile extends StatefulWidget {
  const _PickTile({
    required this.semanticLabel,
    required this.onTap,
    required this.child,
    this.dashed = false,
  });

  final String semanticLabel;
  final VoidCallback? onTap;
  final Widget child;

  /// "New dog": a dashed outline, nothing in it yet.
  final bool dashed;

  @override
  State<_PickTile> createState() => _PickTileState();
}

class _PickTileState extends State<_PickTile> {
  bool _down = false;

  void _press(bool down) {
    if (widget.onTap == null || _down == down) return;
    setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.card),
      side: widget.dashed ? BorderSide.none : BorderSide(color: t.rule),
    );
    Widget tile = Material(
      color: widget.dashed ? Colors.transparent : t.raised,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        child: widget.child,
      ),
    );
    if (widget.dashed) {
      // A dashed pencil loop (R9-10, handdrawn.html "Scan: pick").
      tile = CustomPaint(
        foregroundPainter: PencilPainter(
          seed: 'pick-new',
          color: t.inkMuted,
          shape: PencilShape.rect,
          radius: AppRadius.card,
          width: 1.5,
          passes: 1,
          amp: 1,
          dash: const (6.0, 5.0),
        ),
        child: tile,
      );
    }
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down && !AppMotion.reduced(context) ? 0.97 : 1,
        duration: AppMotion.durationOf(context, AppSprings.snappy),
        curve: AppMotion.curveOf(context, AppSprings.snappy),
        child: tile,
      ),
    );
  }
}

/// A dog's tile: its photo taped in, its name in serif 22 and how far away
/// its pin is in mono.
class _DogFace extends StatelessWidget {
  const _DogFace({required this.dog, this.metres, this.saving = false});

  final Dog dog;
  final double? metres;
  final bool saving;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final metres = this.metres;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TapedPhoto(
          padding: const EdgeInsets.fromLTRB(10, 14, 10, 6),
          // One light pencil pass frames the photo (R9-10).
          photo: CustomPaint(
            foregroundPainter: PencilPainter(
              seed: 'pick-${dog.id}',
              color: t.inkMuted,
              shape: PencilShape.rect,
              radius: 0,
              width: 1.2,
              passes: 1,
              amp: 0.7,
            ),
            child: AspectRatio(
              aspectRatio: 1,
              child: LayoutBuilder(
                builder: (context, box) => Stack(
                  fit: StackFit.expand,
                  children: [
                    DogPhoto(dog: dog, size: box.maxWidth, borderRadius: 0),
                    if (saving)
                      ColoredBox(
                        color: t.paper.withValues(alpha: 0.6),
                        child: const Center(
                          child: SizedBox.square(
                            dimension: 28,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.s, 0, AppSpace.s, AppSpace.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The whole name, wrapped if long.
              Text(
                dog.name,
                style: text.headlineSmall
                    ?.copyWith(fontSize: 22, height: 26 / 22),
              ),
              if (metres != null)
                Text(
                  distanceTag(metres),
                  style: text.labelMedium?.copyWith(color: t.inkMuted),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The last tile: a plus and "New dog".
class _NewDogFace extends StatelessWidget {
  const _NewDogFace();

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 120),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.m),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            PencilGlyphIcon(
              PencilGlyph.plus,
              size: 30,
              seed: 'pick-new',
              color: t.ink,
              width: 2,
            ),
            const SizedBox(height: AppSpace.xs),
            Text(
              'New dog',
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontSize: 22, height: 26 / 22),
            ),
          ],
        ),
      ),
    );
  }
}


/// The reveal's photo grows into place from 0.92 on the hero spring (spec
/// 3.2); under Reduce Motion it only fades in.
class _GrowIn extends StatelessWidget {
  const _GrowIn({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.durationOf(context, AppSprings.hero),
      curve: AppMotion.curveOf(context, AppSprings.hero),
      builder: (context, v, child) => Opacity(
        opacity: reduced ? v.clamp(0.0, 1.0) : 1,
        child: Transform.scale(
          scale: reduced ? 1 : 0.92 + 0.08 * v,
          child: child,
        ),
      ),
      child: child,
    );
  }
}
