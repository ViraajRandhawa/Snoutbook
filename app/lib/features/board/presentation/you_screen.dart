import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/motion/springs.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/notebook_type.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/count_up.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/large_title_scaffold.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../core/widgets/segmented_control.dart';
import '../../../data/board/board_repository.dart';
import '../../../data/board/pack_board.dart';
import '../../auth/application/auth_controller.dart';
import '../../shell/application/policy_notice.dart';
import '../../shell/application/tab_reset.dart';
import '../../shell/presentation/main_shell.dart' show ShellTab;
import '../application/area_dogs.dart';
import 'board_widgets.dart';
import 'rank_ladder.dart';
import 'you_header.dart';
import '../../../data/users/username_repository.dart';
import '../../auth/presentation/account_sheet.dart';
import '../../auth/application/signed_out.dart';

enum BoardTab { people, dogs }

enum DogScope { area, everywhere }

/// Places the board shows: the top three as dials, then rows 4 to 10.
const shownPlaces = 10;

/// Your rank as last seen this session, per person and period: when it goes
/// up, the phone taps lightly as the numbers land (spec 3.7).
final _seenRanks = <String, int>{};

/// YOU (round 8, B1-B4): yourself and the pack board, points only. Settings
/// is pushed from the gear; the dot on it (and on the tab) says the Privacy
/// Policy changed (G4).
class YouScreen extends ConsumerStatefulWidget {
  const YouScreen({
    super.key,
    this.now,
    this.initialPeriod = BoardPeriod.allTime,
  });

  /// The period the board opens on. A switch holds while the screen lives.
  final BoardPeriod initialPeriod;

  /// The clock, for tests.
  final DateTime Function()? now;

  @override
  ConsumerState<YouScreen> createState() => _YouScreenState();
}

class _YouScreenState extends ConsumerState<YouScreen> {
  final _scroll = ScrollController();
  BoardTab _tab = BoardTab.people;
  late BoardPeriod _period = widget.initialPeriod;
  DogScope _scope = DogScope.area;

  /// What each board last read, by [_key]: switching back shows it at once.
  final _people = <String, List<BoardRow>>{};
  final _dogs = <String, (List<DogScore>, bool)>{};
  final _errors = <String>{};

  /// The week each board was read in: last week's is not this week's.
  final _readIn = <String, String>{};
  int _generation = 0;

  DateTime get _now => (widget.now ?? DateTime.now)();
  String get _key => _keyFor(_tab);

  /// The people board doesn't depend on the dog board's scope.
  String _keyFor(BoardTab tab) => tab == BoardTab.people
      ? 'people/${_period.name}'
      : 'dogs/${_period.name}/${_scope.name}';

  /// Whether You shows; null until the first build.
  bool? _shown;
  late final AppLifecycleListener _lifecycle;
  Timer? _weekEnd;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
    _lifecycle = AppLifecycleListener(onResume: () {
      if (_shown ?? false) _refresh();
    });
    _awaitWeekEnd();
  }

  /// Monday comes while You is open: last week's board goes, so this week's
  /// is read. Hidden, it is read when You shows again.
  void _awaitWeekEnd() {
    _weekEnd = Timer(weekLeft(_now) + const Duration(seconds: 1), () {
      if (_shown ?? false) _refresh();
      _awaitWeekEnd();
    });
  }

  /// The page lives on under another tab or a full page (Add dog, a dog), and
  /// the app for days: points earned meanwhile, or a new week, are not on the
  /// board it read before. Tickers stop while a page is hidden either way.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final before = _shown;
    _shown = TickerMode.valuesOf(context).enabled;
    if (before == false && _shown!) _refresh();
  }

  /// Reads what shows again, unasked: the board and, with the dogs' board
  /// open, the people's too: your own place above it comes from there.
  void _refresh() {
    unawaited(_reload(quiet: true));
    if (_tab != BoardTab.people) {
      unawaited(_reload(board: BoardTab.people, quiet: true));
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _weekEnd?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// "We couldn't refresh the board" is up, or waiting its turn.
  bool _saying = false;

  /// Reads can answer out of order: the newest one that did, by [_key].
  final _landed = <String, int>{};
  int _reads = 0;

  /// Whether [key]'s board was read, and, for a week, in [week].
  bool _fresh(String key, BoardPeriod period, String week) {
    final readIn = _readIn[key];
    return readIn != null && (period != BoardPeriod.week || readIn == week);
  }

  /// Reads [board], or the one that shows. [quiet]: nobody asked for it, so a
  /// failure leaves the board as it is, and one that was asked for meanwhile
  /// still says when it fails.
  Future<void> _reload({BoardTab? board, bool quiet = false}) async {
    final generation = quiet ? _generation : ++_generation;
    final read = ++_reads;
    final tab = board ?? _tab;
    final key = _keyFor(tab);
    final period = _period;
    final scope = _scope;
    final week = weekKeyOf(_now);
    final boards = ref.read(boardRepositoryProvider);
    bool late() => read < (_landed[key] ?? 0);
    try {
      if (tab == BoardTab.people) {
        final rows = await boards.top(period, BoardMetric.points, week: week);
        if (!mounted || late()) return;
        _landed[key] = read;
        setState(() {
          _people[key] = rows;
          _readIn[key] = week;
          _errors.remove(key);
        });
        if (generation == _generation) _notePassing(rows, period, week);
        return;
      }
      List<DogScore> dogs;
      var noArea = false;
      if (scope == DogScope.everywhere) {
        dogs = await boards.topDogs(period, week: week);
      } else {
        final ids = await _areaDogIds();
        noArea = ids == null;
        dogs = ids == null || ids.isEmpty
            ? const []
            : await boards.topDogs(period, week: week, ids: ids);
      }
      if (!mounted || late()) return;
      // The phone didn't find itself this time: the dogs it had stay.
      if (quiet && noArea && _fresh(key, period, week)) return;
      _landed[key] = read;
      setState(() {
        _dogs[key] = (dogs, noArea);
        _readIn[key] = week;
        _errors.remove(key);
      });
    } on Object {
      if (!mounted || late()) return;
      if (!_fresh(key, period, week)) {
        setState(() => _errors.add(key));
      } else if (generation == _generation && !quiet) {
        // Once, until it has gone: every switch between boards may fail like
        // this. Other messages (an Undo) are left alone.
        if (_saying) return;
        _saying = true;
        unawaited(ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(
                content: Text(
                    'We couldn’t refresh the board. Check your connection.')))
            .closed
            .whenComplete(() => _saying = false));
      }
    }
  }

  /// The area's dog ids, held open until they arrive. Read alone, the
  /// autoDispose provider is dropped at the end of the frame, long before the
  /// phone has a position, and the board said it couldn't load (R9-4).
  Future<List<String>?> _areaDogIds() async {
    final sub = ref.listenManual(areaDogIdsProvider.future, (_, _) {});
    try {
      return await sub.read();
    } finally {
      sub.close();
    }
  }

  /// A light tap when your rank went up since you last looked, timed to land
  /// with the count-up.
  void _notePassing(List<BoardRow> rows, BoardPeriod period, String week) {
    final uid = ref.read(currentUserProvider)?.uid;
    if (uid == null) return;
    final ranked = _ranked(rows, period, week);
    final i = ranked.indexWhere((r) => r.uid == uid);
    if (i < 0) return;
    final seen = '$uid/${period.name}';
    final before = _seenRanks[seen];
    _seenRanks[seen] = i + 1;
    if (before != null && i + 1 < before) {
      Timer(CountUp.duration + const Duration(milliseconds: 250), () {
        if (mounted) Haptics.light();
      });
    }
  }

  List<BoardRow> _ranked(List<BoardRow> rows, BoardPeriod period, String week) =>
      namedRows([
        for (final r in rows)
          if (r.score.value(period, BoardMetric.points, week) > 0) r,
      ]);

  void _choose({BoardTab? tab, BoardPeriod? period, DogScope? scope}) {
    setState(() {
      _tab = tab ?? _tab;
      _period = period ?? _period;
      _scope = scope ?? _scope;
    });
    unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) {
    // Tapping You while it shows goes back to the top.
    ref.onTabReset(ShellTab.you, () {
      if (_scroll.hasClients) {
        unawaited(_scroll.animateTo(0,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut));
      }
    });
    final user = ref.watch(currentUserProvider);
    final uid = user?.uid;
    final mine = uid == null
        ? const Score()
        : ref.watch(myScoreProvider(uid)).value ?? const Score();
    final week = weekKeyOf(_now);
    final policy = ref.watch(policyNoticeProvider);
    final visitor = user == null && ref.watch(signedOutBrowsingProvider);

    // Last week's rows are no answer for this week: they wait for theirs.
    final peopleKey = _keyFor(BoardTab.people);
    final people =
        _fresh(peopleKey, _period, week) ? _people[peopleKey] : null;
    final ranked = people == null ? null : _ranked(people, _period, week);
    final myIndex = ranked?.indexWhere((r) => r.uid == uid) ?? -1;
    final myRank = myIndex < 0 ? null : myIndex + 1;

    Widget? bar;
    if (_tab == BoardTab.people &&
        ranked != null &&
        ranked.isNotEmpty &&
        uid != null &&
        (myRank == null || myRank > shownPlaces)) {
      int value(Score s) => s.value(_period, BoardMetric.points, week);
      bar = YouBar(
        line: youLine(
          rank: myRank,
          mine: myRank == null ? value(mine) : value(ranked[myIndex].score),
          above: myRank == null ? ranked.last : ranked[myIndex - 1],
          value: value,
        ),
      );
    }

    return LargeTitleScaffold(
      title: 'You',
      controller: _scroll,
      onRefresh: _reload,
      trailing: _GearButton(
        dot: policy,
        onPressed: () => unawaited(context.push('/settings')),
      ),
      bottom: bar,
      slivers: [
        if (visitor)
          SliverToBoxAdapter(
            child: Padding(
              padding:
                  const EdgeInsets.fromLTRB(AppSpace.m, 14, AppSpace.m, 22),
              child: FilledButton(
                key: const Key('you-sign-up'),
                onPressed: () => requireAccount(context, 'join the pack board'),
                child: const Text('Join the pack board'),
              ),
            ),
          )
        else ...[
        // R9-2: you on a taped card, then the ranks across the page, then
        // the board.
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.m, 14, AppSpace.m, 22),
            child: YouHeader(
              user: user,
              score: mine,
              rank: myRank,
              rankLabel:
                  _period == BoardPeriod.week ? 'THIS WEEK' : 'ALL TIME',
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.m, 0, AppSpace.m, AppSpace.l),
            child: RankLadder(points: mine.points),
          ),
        ),
        ],
        SliverToBoxAdapter(child: _controls(context)),
        SliverToBoxAdapter(
          child: AnimatedSwitcher(
            duration: AppMotion.durationOf(context, AppSprings.quick),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: [...previous, ?current],
            ),
            transitionBuilder: (child, animation) {
              final fade = FadeTransition(opacity: animation, child: child);
              if (AppMotion.reduced(context)) return fade;
              // People/Dogs: cross-fade and slide 8 pt (spec 3.7).
              return SlideTransition(
                position: Tween(
                  begin: const Offset(0, 0.02),
                  end: Offset.zero,
                ).animate(animation),
                child: fade,
              );
            },
            child: KeyedSubtree(
              key: ValueKey('$_key/${_loaded ? 'in' : 'wait'}'),
              child: _tab == BoardTab.people
                  ? _peopleBoard(context, ranked, uid, week)
                  : _dogBoard(context, week),
            ),
          ),
        ),
        SliverToBoxAdapter(child: SizedBox(height: bar == null ? 32 : 80)),
      ],
    );
  }

  bool get _loaded =>
      _errors.contains(_key) || _fresh(_key, _period, weekKeyOf(_now));

  Widget _controls(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.m, 0, AppSpace.m, AppSpace.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Heading(Text(
                'THE BOARD',
                style: Theme.of(context)
                    .textTheme
                    .labelMedium
                    ?.copyWith(color: context.snout.inkMuted),
              )),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: NotebookSegmented<BoardTab>(
                  values: BoardTab.values,
                  labels: const ['People', 'Dogs'],
                  selected: _tab,
                  segmentKeys: const [Key('board-people'), Key('board-dogs')],
                  onChanged: (tab) => _choose(tab: tab),
                ),
              ),
              const SizedBox(width: AppSpace.s),
              _Menu<BoardPeriod>(
                key: const Key('board-period'),
                value: _period,
                labels: const {
                  BoardPeriod.week: 'This week',
                  BoardPeriod.allTime: 'All time',
                },
                onChanged: (p) => _choose(period: p),
              ),
            ],
          ),
          if (_tab == BoardTab.dogs)
            _Menu<DogScope>(
              key: const Key('board-scope'),
              value: _scope,
              labels: const {
                DogScope.area: 'Near you',
                DogScope.everywhere: 'Everywhere',
              },
              onChanged: (s) => _choose(scope: s),
            ),
        ],
      ),
    );
  }

  Widget _wait() => const Padding(
        padding: EdgeInsets.all(AppSpace.xl),
        child: Loading(child: Center(child: CupertinoActivityIndicator())),
      );

  Widget _note(BuildContext context, String words) => Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.m, AppSpace.m, AppSpace.m, 0),
        child: Text(words, style: notebookNote(context.snout)),
      );

  Widget _couldNotLoad(BuildContext context) => Announced(_note(
      context, 'We couldn’t load the board. Pull down to try again.'));

  Widget _resets(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: AppSpace.l, bottom: AppSpace.s),
        child: Text(
          resetsInLabel(_now),
          key: const Key('board-resets'),
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .labelSmall
              ?.copyWith(color: context.snout.inkMuted),
        ),
      );

  Widget _peopleBoard(
    BuildContext context,
    List<BoardRow>? ranked,
    String? uid,
    String week,
  ) {
    if (_errors.contains(_key)) return _couldNotLoad(context);
    if (ranked == null) return _wait();
    if (ranked.isEmpty) {
      return _note(
          context, 'Scan a dog someone else added and you’re on the board.');
    }
    int pts(Score s) => s.value(_period, BoardMetric.points, week);
    // Two people may share a name; the username tells them apart (sb39).
    String? handle(String uid) => ref.watch(usernameOfProvider(uid)).value;
    String sub(String uid, Score s) {
      final met = s.value(_period, BoardMetric.met, week);
      final added = s.value(_period, BoardMetric.added, week);
      final h = handle(uid);
      return '${h == null ? '' : '@$h · '}$met MET · $added ADDED';
    }

    final shown = ranked.take(shownPlaces).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.l),
          child: TopDials(entries: [
            for (var i = 0; i < shown.length && i < 3; i++)
              DialEntry(
                rank: i + 1,
                name: shown[i].score.name!,
                value: pts(shown[i].score),
                unit: 'PTS',
                you: shown[i].uid == uid,
                uid: shown[i].uid,
                handle: handle(shown[i].uid),
              ),
          ]),
        ),
        if (_period == BoardPeriod.week)
          _resets(context)
        else
          const SizedBox(height: AppSpace.l),
        for (var i = 3; i < shown.length; i++)
          LedgerRow(
            key: ValueKey('board-row-${shown[i].uid}'),
            rank: i + 1,
            name: shown[i].score.name!,
            sub: sub(shown[i].uid, shown[i].score),
            value: pts(shown[i].score),
            unit: 'PTS',
            you: shown[i].uid == uid,
            uid: shown[i].uid,
            delay: Duration(milliseconds: 300 + 20 * (i - 3)),
          ),
      ],
    );
  }

  Widget _dogBoard(BuildContext context, String week) {
    if (_errors.contains(_key)) return _couldNotLoad(context);
    final read = _fresh(_key, _period, week) ? _dogs[_key] : null;
    if (read == null) return _wait();
    final (dogs, noArea) = read;
    if (dogs.isEmpty) {
      return _note(
        context,
        _scope == DogScope.area && noArea
            ? 'Turn on location to see the dogs near you, or choose '
                'Everywhere.'
            : _period == BoardPeriod.week
                ? 'No dog has been scanned here yet this week.'
                : 'No dog has been scanned here yet.',
      );
    }
    final shown = dogs.take(shownPlaces).toList();
    void open(DogScore d) => unawaited(context.push('/dog/${d.dogId}'));
    String unit(int n) => n == 1 ? 'SCAN' : 'SCANS';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.l),
          child: TopDials(entries: [
            for (var i = 0; i < shown.length && i < 3; i++)
              DialEntry(
                rank: i + 1,
                name: shown[i].name ?? 'A dog',
                value: shown[i].value(_period, week),
                unit: unit(shown[i].value(_period, week)),
                dogId: shown[i].dogId,
                onTap: () => open(shown[i]),
              ),
          ]),
        ),
        if (_period == BoardPeriod.week)
          _resets(context)
        else
          const SizedBox(height: AppSpace.l),
        for (var i = 3; i < shown.length; i++)
          LedgerRow(
            key: ValueKey('board-dog-${shown[i].dogId}'),
            rank: i + 1,
            name: shown[i].name ?? 'A dog',
            value: shown[i].value(_period, week),
            unit: unit(shown[i].value(_period, week)),
            delay: Duration(milliseconds: 300 + 20 * (i - 3)),
            onTap: () => open(shown[i]),
          ),
      ],
    );
  }
}

/// The gear that pushes Settings, with a tomato dot while the Privacy Policy
/// change is unread (G4).
class _GearButton extends StatelessWidget {
  const _GearButton({required this.dot, required this.onPressed});

  final bool dot;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        BarIconButton(
          key: const Key('you-settings'),
          icon: PhosphorIcons.gear(),
          label: dot ? 'Settings, Privacy Policy updated' : 'Settings',
          onPressed: onPressed,
        ),
        if (dot)
          Positioned(
            key: const Key('settings-badge'),
            top: 8,
            right: 7,
            child: IgnorePointer(
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: t.tomato,
                  shape: BoxShape.circle,
                  border: Border.all(color: t.paper, width: 1.5),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// `This week ▾`: a pull-down of [labels].
class _Menu<T> extends StatelessWidget {
  const _Menu({
    super.key,
    required this.value,
    required this.labels,
    required this.onChanged,
  });

  final T value;
  final Map<T, String> labels;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return PopupMenuButton<T>(
      initialValue: value,
      tooltip: '',
      color: t.raised,
      // The open menu is a card in a pencil loop (R9-10).
      shape: PencilRRectBorder(
        side: BorderSide(color: t.ink, width: 1.5),
        seed: 'menu-${labels.values.join('|')}',
      ),
      elevation: 0,
      position: PopupMenuPosition.under,
      onSelected: (v) {
        Haptics.selection();
        if (v != value) onChanged(v);
      },
      itemBuilder: (context) => [
        for (final MapEntry(:key, value: label) in labels.entries)
          PopupMenuItem<T>(
            key: Key('menu-$label'),
            value: key,
            child: Row(
              children: [
                Expanded(child: Text(label, style: text.bodyLarge)),
                if (key == value)
                  PencilGlyphIcon(
                    PencilGlyph.check,
                    size: 18,
                    seed: 'menu-$label',
                    color: t.ink,
                  ),
              ],
            ),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(labels[value]!, style: text.labelLarge),
            const SizedBox(width: 4),
            PencilGlyphIcon(
              PencilGlyph.caret,
              size: 14,
              seed: 'caret-${labels[value]}',
              color: t.ink,
            ),
          ],
        ),
      ),
    );
  }
}
