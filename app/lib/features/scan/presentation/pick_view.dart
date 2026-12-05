part of 'scan_result_view.dart';

/// "Which dog is this?" (ADR-0038, round 7): the dogs that live around the
/// scan, nearest first, and "None of these". Picking one shows what other
/// people did with that dog this week; picking none starts Add dog with this
/// photo. Nothing the AI computes is shown ([kAiMatching] is off).
class _PickView extends ConsumerStatefulWidget {
  const _PickView({
    super.key,
    required this.photo,
    required this.round,
    required this.onReset,
    this.onConfirmPick,
    this.onChoosePlace,
  });

  final Uint8List photo;
  final PickRound round;
  final VoidCallback onReset;

  /// Counts a saved pick (`POST /v1/meets`). Null for a gallery photo: it
  /// counts nothing.
  final Future<PickAnswer> Function(String dogId)? onConfirmPick;

  /// Scans the photo again at a spot the person puts on the map: offered when
  /// nobody knows where the dog was.
  final VoidCallback? onChoosePlace;

  @override
  ConsumerState<_PickView> createState() => _PickViewState();
}

/// The vaguest fix a new dog's pin may start at (as on the map's "here").
const _finePlaceMetres = 100.0;

/// How long "None of these" waits for the server before going on.
const _noneTimeout = Duration(seconds: 8);

/// How long a saved pick waits for its meet and the tally before the reveal.
const kMeetTimeout = Duration(seconds: 10);

class _PickViewState extends ConsumerState<_PickView> {
  static const _none = -1;

  /// The option tapped: an index, [_none], or null.
  int? _selected;
  bool _busy = false;

  /// Why the last try was not saved, as shown above the button.
  String? _problem;

  /// The round as offered now: a dog that is gone drops out of it.
  late PickRound _round = widget.round;

  /// The answer, once given: [_none] or an index.
  int? _answer;
  bool _recorded = false;
  bool _quotaUsed = false;

  /// The pick was made but could not be kept: no receipt to keep it under,
  /// or the server's view of the area didn't have the dog yet.
  bool _notSaved = false;

  /// The receipt the pick was saved under.
  String? _scanId;

  /// The pick was saved on an earlier try, with the photo allowed to teach.
  bool _taughtBefore = false;
  MeetSlip? _meet;
  PickTally? _tally;
  PickStreak? _streak;
  DogWeek? _week;

  List<Dog> get _options => _round.options;

  /// Whether a pick here can be kept at all, before the ticket is in.
  bool get _canKeep =>
      _round.offer.ticket != null || _round.ticketLater != null;

  Future<void> _confirm() async {
    final selected = _selected;
    if (selected == null || _busy) return;
    if (selected == _none) return _confirmNone();
    final me = ref.read(currentUserProvider);
    final dog = _options[selected];
    setState(() {
      _busy = true;
      _problem = null;
    });
    final ticket = await _round.ticket();
    if (!mounted) return;
    if (me == null || ticket == null) {
      // Nothing to record it under: show the answer, no points.
      setState(() {
        _busy = false;
        _notSaved = me != null && _canKeep;
        _answer = selected;
      });
      return;
    }
    try {
      if (!await _noteAccepted(me.uid, dog.name) || !mounted) return;
      // Read after the note, where it can be turned off.
      final trainingOk = ref.read(trainingChoiceProvider.notifier).allows(me.uid);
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
      } on QuotaUsedUp {
        _quotaUsed = true;
      } on AlreadyPicked catch (e) {
        if (e.dogId != dog.id) {
          _problem = _alreadySaved(e.dogId);
          return;
        }
        // The same dog, saved on an earlier try.
        _recorded = true;
        _scanId = ticket.scanId;
        _taughtBefore = e.trainingOk;
      }
      if (_recorded && mounted) {
        await _confirmMeet(dog.id);
        await _loadTally(repo, me.uid);
      }
      _answer = _options.indexWhere((d) => d.id == dog.id);
    } on Object {
      _problem = 'Couldn’t save that. Try again.';
      if (mounted) await _checkStillThere(dog);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _alreadySaved(String? dogId) {
    if (dogId == null) {
      return 'This scan is already saved as “None of these”.';
    }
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
      _week = a.dog;
    }

    try {
      final answer = confirm(dogId);
      try {
        take(await answer.timeout(kMeetTimeout));
      } on TimeoutException {
        answer.then((a) {
          if (mounted) setState(() => take(a));
        }).ignore();
      }
    } on Object {
      _meet = null;
      _week = null;
    }
  }

  Future<void> _loadTally(ConfirmationRepository repo, String uid) async {
    try {
      final picks = await repo.myPicks(uid).timeout(kMeetTimeout);
      if (kAiMatching) {
        _tally = PickTally.of(picks);
      } else {
        _streak = PickStreak.of(picks, DateTime.now(),
            more: picks.length >= kTallyPicks);
      }
    } on Object {
      _tally = null;
      _streak = null;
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
    _selected = null;
    _problem = '${dog.name} is no longer on Snoutbook.';
  }

  Future<void> _confirmNone() async {
    setState(() => _busy = true);
    await _recordNone();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _answer = _none;
    });
  }

  /// Best effort: a person with a new dog is never held up by the record.
  Future<void> _recordNone() async {
    final me = ref.read(currentUserProvider);
    if (me == null || _recorded) return;
    final ticket = await _round.ticket(wait: _noneTimeout);
    if (ticket == null) return;
    try {
      await ref
          .read(confirmationRepositoryProvider)
          .pick(uid: me.uid, dog: null, round: _round, ticket: ticket)
          .timeout(_noneTimeout);
      _recorded = true;
      _scanId = ticket.scanId;
    } on TimeoutException {
      // Queued: it goes up, and the link after it, when there is a connection.
      _recorded = true;
      _scanId = ticket.scanId;
    } on Object {
      _recorded = false;
    }
  }

  Future<void> _addDog() async {
    if (_busy) return;
    if (ref.exists(registerWizardProvider)) {
      final draft = ref.read(registerWizardProvider);
      if (draft.bodyPhotos.isNotEmpty || draft.name.trim().isNotEmpty) {
        final replace = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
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
    // With no dogs to choose from, adding it is the answer "none".
    if (_answer == null) {
      setState(() => _busy = true);
      await _recordNone();
      if (!mounted) return;
      setState(() => _busy = false);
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
      scanId: _recorded ? _scanId : null,
    ));
    unawaited(context.push('/register'));
  }

  /// The first pick explains what it keeps; later ones go straight through.
  Future<bool> _noteAccepted(String uid, String name) async {
    final seen = ref.read(pickNoteSeenProvider);
    if (await seen.by(uid)) return true;
    if (!mounted) return false;
    final ok = await showSpringSheet<bool>(
      context: context,
      builder: (context, scroll) => PickNote(scroll: scroll, name: name),
    );
    if (ok != true) return false;
    await seen.save(uid);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    // Kept alive here: a bare read in _confirm would find auth still loading.
    ref.watch(currentUserProvider);
    final answer = _answer;
    if (answer == _none || (answer == null && _options.isEmpty)) {
      return _newDog(context);
    }
    return answer == null ? _choose(context) : _reveal(context, _options[answer]);
  }

  Widget _choose(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final selected = _selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: AppSpace.m),
            children: [
              _PhotoHeader(photo: widget.photo),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpace.l, AppSpace.m, AppSpace.l, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      header: true,
                      child: Text('Which dog is this?',
                          style: theme.textTheme.headlineMedium),
                    ),
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      'These dogs live around here, nearest first. Pick the '
                      'one you saw.',
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: t.inkMuted),
                    ),
                    const SizedBox(height: AppSpace.m),
                    for (var i = 0; i < _options.length; i += 2) ...[
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: _tile(i)),
                            const SizedBox(width: AppSpace.s),
                            Expanded(
                              child: i + 1 < _options.length
                                  ? _tile(i + 1)
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpace.s),
                    ],
                    _PickTile(
                      selected: selected == _none,
                      semanticLabel: 'None of these',
                      onTap: _busy
                          ? null
                          : () => setState(() => _selected = _none),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpace.m),
                        child: Text(
                          'None of these',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_problem case final problem?)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.xs),
                  child: Text(
                    problem,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: t.redPencil),
                  ),
                ),
              if (_canKeep && ref.watch(currentUserProvider) != null) ...[
                const TrainingChoiceSwitch(),
                const SizedBox(height: AppSpace.s),
              ],
              FilledButton(
                onPressed: selected == null || _busy ? null : _confirm,
                child: Text(switch (selected) {
                  null => 'Pick a dog',
                  _none => 'It’s none of these',
                  final int i => 'It’s ${_options[i].name}',
                }),
              ),
              TextButton(
                onPressed: _busy ? null : widget.onReset,
                child: const Text('Scan another dog'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tile(int i) {
    final dog = _options[i];
    // No area: on the one dog from elsewhere it would say which that is.
    return _PickTile(
      selected: _selected == i,
      semanticLabel: dog.name,
      onTap: _busy ? null : () => setState(() => _selected = i),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: LayoutBuilder(
              builder: (context, box) =>
                  DogPhoto(dog: dog, size: box.maxWidth, borderRadius: 2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpace.xs),
            child: Text(dog.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium),
          ),
        ],
      ),
    );
  }

  Widget _reveal(BuildContext context, Dog dog) {
    final t = context.snout;
    final theme = Theme.of(context);
    final offer = _round.offer;
    final same = offer.topDogId == dog.id;
    final big = theme.textTheme.displayLarge;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: t.inkMuted);
    return _Reveal(
      builder: (context, beat) => ListView(
        padding: const EdgeInsets.only(bottom: AppSpace.l),
        children: [
          _PhotoHeader(
            photo: widget.photo,
            badge: Transform.scale(
              scale: beat.badge,
              child: _DogBadge(dog: dog),
            ),
            side: Opacity(
              opacity: beat.stamp,
              child: _StampLine(
                icon: PhosphorIcons.checkCircle(),
                text: 'Your pick',
                color: t.ink,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.l, AppSpace.s, AppSpace.l, 0),
            child: Semantics(
              header: true,
              child: Text(dog.name, style: big),
            ),
          ),
          _Body(
            beat: beat,
            children: [
              if (kAiMatching)
                Text(
                  switch ((offer.topDogId, _round.topName)) {
                    (null, _) => 'Snoutbook had no guess.',
                    _ when same => 'Snoutbook guessed ${dog.name} too.',
                    (_, final name?) => 'Snoutbook guessed $name.',
                    _ => 'Snoutbook guessed another dog.',
                  },
                  style: theme.textTheme.titleMedium
                      ?.copyWith(color: same ? t.greenInk : t.ink),
                ),
              if (!kAiMatching && _week != null)
                Text(
                  weekLine(dog.name, _week!),
                  style: theme.textTheme.titleMedium,
                ),
              if (_streak case final streak? when streak.picks > 0) ...[
                const SizedBox(height: AppSpace.xs),
                Text(streakLine(streak), style: muted),
              ],
              if (_notSaved) ...[
                const SizedBox(height: AppSpace.xs),
                Text(
                  'We couldn’t keep this pick, so it doesn’t count. '
                  'Try scanning again in a few minutes.',
                  style: muted,
                ),
              ],
              if (_tally case final tally? when tally.total > 0) ...[
                const SizedBox(height: AppSpace.xs),
                Text(
                  'Same dog as Snoutbook: ${tally.same} of ${tally.total}'
                  '${tally.streak > 1 ? ' · ${tally.streak} in a row' : ''}',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: t.inkMuted),
                ),
              ],
              if (_quotaUsed) ...[
                const SizedBox(height: AppSpace.xs),
                Text(
                  'You’ve picked $kPendingPerDay dogs today, so this one '
                  'isn’t saved.',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: t.inkMuted),
                ),
              ],
              if (_taughtBefore) ...[
                const SizedBox(height: AppSpace.xs),
                Text(
                  'This pick was already saved, with the photo allowed to '
                  'teach Snoutbook.',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: t.inkMuted),
                ),
              ],
              if (_meet case final meet?) ...[
                const SizedBox(height: AppSpace.m),
                MeetSlipCard(meet: meet, dogName: dog.name),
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
            ],
          ),
        ],
      ),
    );
  }

  /// None of them, or nobody on file near here.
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
                header: true,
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
                Text(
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

/// One choice in the grid: a tap selects it, the button below confirms.
class _PickTile extends StatelessWidget {
  const _PickTile({
    required this.selected,
    required this.semanticLabel,
    required this.onTap,
    required this.child,
  });

  final bool selected;
  final String semanticLabel;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Semantics(
      button: true,
      selected: selected,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: t.raised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
          side: BorderSide(
            color: selected ? t.ink : t.rule,
            width: selected ? 3 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: child),
      ),
    );
  }
}

/// The first-time note: what a pick keeps, who sees it, and that a checked photo
/// teaches Snoutbook, with the switch to turn that off (Q-006).
class PickNote extends StatelessWidget {
  const PickNote({super.key, required this.scroll, required this.name});

  final ScrollController scroll;
  final String name;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return ListView(
      controller: scroll,
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(AppSpace.l, 0, AppSpace.l, AppSpace.l),
      children: [
        Text('Before your first pick', style: text.headlineMedium),
        const SizedBox(height: AppSpace.s),
        Text(
          'We keep your pick, and this crop of the dog until Snoutbook has '
          'checked it. A checked photo then stays to teach Snoutbook to '
          'recognise dogs, unless you turn that off here. You can turn it off '
          'later in Settings too, for the picks you make after that. $name’s '
          'owner never sees who picked. It’s never sold or used for ads.',
          style: text.bodyMedium?.copyWith(color: t.inkMuted),
        ),
        const SizedBox(height: AppSpace.s),
        const TrainingChoiceSwitch(),
        const SizedBox(height: AppSpace.m),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text('Yes, it’s $name'),
        ),
        const SizedBox(height: AppSpace.s),
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

/// "3 others picked Bruno this week": counted by people, never the AI.
String weekLine(String name, DogWeek week) => switch (week) {
      DogWeek(firstThisWeek: true) => 'You’re the first to spot $name this week.',
      DogWeek(weekPickers: 1) => '1 other person picked $name this week.',
      DogWeek(weekPickers: final n) when n > 1 =>
        '$n others picked $name this week.',
      _ => 'You’re the first to spot $name this week.',
    };

/// "12 dogs named · 3 days in a row".
String streakLine(PickStreak s) {
  final picks = '${s.picks}${s.more ? '+' : ''} '
      '${s.picks == 1 && !s.more ? 'dog' : 'dogs'} named';
  return s.days > 1 ? '$picks · ${s.days} days in a row' : picks;
}
