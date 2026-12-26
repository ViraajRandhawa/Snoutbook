import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/notebook_type.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../data/push/push_repository.dart';
import '../application/intro_seen.dart';

/// One page of the intro.
typedef IntroPage = ({String stamp, String title, String body, String? meta});

/// The 4-page onboarding flow (M1 Option B, 2026-12-19).
/// The last page only shows where push works ([introPagesProvider]).
final kIntroPages = <IntroPage>[
  (
    stamp: 'Field notebook',
    title: 'A notebook for street dogs',
    body: 'Give every dog on your street a page with photos, a name, and '
        'where it hangs out.',
    meta: null,
  ),
  (
    stamp: 'Scan',
    title: 'Which dog is it?',
    body: 'Take a photo of a dog. Snoutbook shows you the dogs that live '
        'nearby. Pick the one you see, or add a new one.',
    meta: null,
  ),
  (
    stamp: 'Explore',
    title: 'Look around first',
    body: 'Browse the map freely. Make an account whenever you want to scan, '
        'add a dog, or leave a note.',
    meta: '18+ REQUIRED TO CREATE AN ACCOUNT',
  ),
  (
    stamp: 'Dog updates',
    title: 'Want updates near you?',
    body: 'We’ll only ask once. You can pick which updates you want later in '
        'Settings → Dog updates.',
    meta: 'NO SPAM · CHANGE ANYTIME',
  ),
];

/// The pages this phone gets. Android has no push yet (ADR-0049 § 6), so the
/// page that offers notifications is left out there.
final introPagesProvider = Provider<List<IntroPage>>((ref) =>
    ref.watch(pushRepositoryProvider) != null
        ? kIntroPages
        : kIntroPages.sublist(0, kIntroPages.length - 1));

/// The first-run intro (M1 Option B): 4 notebook pages shown once per install
/// at a signed-out launch. Notification permission is asked only here, when
/// tapping "Turn on notifications" on page 4 (never on Skip / Not now, and
/// nowhere else in the app).
class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  final _pages = PageController();
  var _at = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _done({required bool askNotifications}) async {
    if (askNotifications) {
      try {
        final repo = ref.read(pushRepositoryProvider);
        if (repo != null && await repo.canAsk()) {
          await repo.requestPermission();
        }
      } on Object {
        // Best-effort: never block finishing onboarding.
      }
    }
    await ref.read(introSeenProvider.notifier).done();
    if (mounted) context.go('/');
  }

  Future<void> _next() async {
    if (_at == ref.read(introPagesProvider).length - 1) {
      return _done(askNotifications: ref.read(pushRepositoryProvider) != null);
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(_at + 1);
    } else {
      await _pages.nextPage(
          duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final pages = ref.watch(introPagesProvider);
    final push = ref.watch(pushRepositoryProvider) != null;
    final last = _at == pages.length - 1;
    final page = pages[_at];
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${page.stamp} · ${_at + 1} / ${pages.length}'
                              .toUpperCase(),
                          style: theme.textTheme.labelSmall
                              ?.copyWith(color: t.inkMuted),
                        ),
                      ),
                      Visibility(
                        visible: !last,
                        maintainSize: true,
                        maintainAnimation: true,
                        maintainState: true,
                        child: TextButton(
                          key: const Key('intro-skip'),
                          onPressed: () => _done(askNotifications: false),
                          child: const Text('Skip'),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: PageView(
                    controller: _pages,
                    onPageChanged: (i) => setState(() => _at = i),
                    children: [
                      for (var i = 0; i < pages.length; i++)
                        _IntroSlide(index: i, page: pages[i]),
                    ],
                  ),
                ),
                Semantics(
                  label: 'Page ${_at + 1} of ${pages.length}',
                  excludeSemantics: true,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < pages.length; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          width: i == _at ? 22 : 8,
                          height: 8,
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: i == _at
                                ? t.ink
                                : t.inkMuted.withValues(alpha: 0.35),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                      24, AppSpace.m, 24, last && push ? AppSpace.s : AppSpace.l),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FilledButton(
                        key: const Key('intro-next'),
                        onPressed: _next,
                        style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52)),
                        child: Text(!last
                            ? 'Next'
                            : push
                                ? 'Turn on notifications'
                                : 'Look around'),
                      ),
                      if (last && push)
                        TextButton(
                          key: const Key('intro-not-now'),
                          onPressed: () => _done(askNotifications: false),
                          style: TextButton.styleFrom(
                              minimumSize: const Size.fromHeight(44)),
                          child: const Text('Not now'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _IntroSlide extends StatelessWidget {
  const _IntroSlide({required this.index, required this.page});

  final int index;
  final IntroPage page;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: AppSpace.m),
      children: [
        const SizedBox(height: AppSpace.s),
        Center(child: _Illustration(index: index)),
        const SizedBox(height: AppSpace.l),
        Semantics(
          header: true,
          child: Text(page.title,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineMedium),
        ),
        const SizedBox(height: AppSpace.s),
        Text(page.body,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: t.inkMuted)),
        if (page.meta != null) ...[
          const SizedBox(height: AppSpace.s),
          Text(
            page.meta!,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(color: t.inkMuted),
          ),
        ],
      ],
    );
  }
}

class _Illustration extends StatelessWidget {
  const _Illustration({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) => switch (index) {
        // Drawings of a card: past 200 % their words no longer fit it.
        0 => MediaQuery.withClampedTextScaling(
            maxScaleFactor: 2, child: const _DogCardPreview()),
        1 => MediaQuery.withClampedTextScaling(
            maxScaleFactor: 2, child: const _ScanPreview()),
        2 => const _MapPreview(),
        _ => const _DogUpdatesPreview(),
      };
}

class _DogCardPreview extends StatelessWidget {
  const _DogCardPreview();

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return Transform.rotate(
      angle: -0.025,
      child: PencilBorder(
        seed: 'intro-dog-card',
        shape: PencilShape.rect,
        color: t.ink,
        radius: 4,
        fill: t.raised,
        padding: const EdgeInsets.all(14),
        child: SizedBox(
          width: 264,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 150,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: t.mount,
                  border: Border.all(color: t.rule),
                ),
                child: Stack(
                  children: [
                    Center(
                      child: Icon(PhosphorIcons.dog(),
                          size: 64, color: t.inkMuted),
                    ),
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        color: t.highlighter,
                        child: Text('KEY',
                            style: text.labelSmall
                                ?.copyWith(color: t.onHighlighter)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text('Biscuit', style: text.headlineMedium),
                  Flexible(
                    child: Text('NO. 014',
                        style: text.labelSmall?.copyWith(color: t.inkMuted)),
                  ),
                ],
              ),
              Text('INDIRANAGAR · 12TH MAIN',
                  style: text.labelSmall?.copyWith(color: t.inkMuted)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _MiniTag('Friendly', color: t.mint),
                  _MiniTag('Ear notch', color: t.paper),
                ],
              ),
              const SizedBox(height: 8),
              Text('Usually sleeps near the bakery gate.',
                  style: notebookNote(t)),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag(this.label, {required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: t.ink),
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(label.toUpperCase(),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontSize: 10,
              // Dark ink on the colours, the page's own ink on paper.
              color: color == t.paper ? t.ink : t.onHighlighter)),
    );
  }
}

class _ScanPreview extends StatelessWidget {
  const _ScanPreview();

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 280,
          height: 230,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF171B24),
            border: Border.all(color: t.ink, width: 1.5),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration:
                      BoxDecoration(border: Border.all(color: t.camInk)),
                  child: Text('NEW ENTRY',
                      style: text.labelSmall
                          ?.copyWith(fontSize: 10, color: t.camInk)),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  border: Border.all(color: t.camInk),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration:
                          BoxDecoration(shape: BoxShape.circle, color: t.mint),
                    ),
                    const SizedBox(width: 6),
                    Text('DOG IN FRAME',
                        style: text.labelSmall
                            ?.copyWith(fontSize: 10, color: t.camInk)),
                  ],
                ),
              ),
              Icon(PhosphorIcons.dog(), size: 54, color: t.camInk),
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: t.camInk, width: 2.5),
                ),
              ),
            ],
          ),
        ),
        Transform.rotate(
          angle: 0.02,
          child: Container(
            width: 260,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: t.raised,
              border: Border.all(color: t.ink, width: 1.5),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Biscuit', style: text.titleLarge),
                      Text('120 M AWAY',
                          style: text.labelSmall
                              ?.copyWith(fontSize: 10, color: t.inkMuted)),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: t.highlighter,
                    border: Border.all(color: t.ink),
                  ),
                  child: Text('Pick',
                      style: text.labelSmall
                          ?.copyWith(fontSize: 10, color: t.onHighlighter)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MapPreview extends StatelessWidget {
  const _MapPreview();

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    Widget pin(String letter, String name, {bool active = false}) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active ? t.highlighter : t.mount,
                border: Border.all(color: t.ink, width: 1.5),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(letter,
                  style: text.headlineSmall
                      ?.copyWith(color: active ? t.onHighlighter : t.ink)),
            ),
            const SizedBox(height: 2),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: t.raised,
                border: Border.all(color: t.ink),
              ),
              child: Text(name.toUpperCase(),
                  style: text.labelSmall?.copyWith(fontSize: 9)),
            ),
          ],
        );

    return PencilBorder(
      seed: 'intro-map',
      shape: PencilShape.rect,
      color: t.ink,
      radius: 4,
      fill: t.grid,
      child: SizedBox(
        width: 300,
        height: 220,
        child: Stack(
          children: [
            Positioned(
                left: 52, top: 64, child: pin('B', 'Biscuit', active: true)),
            Positioned(right: 54, top: 38, child: pin('M', 'Milo')),
            Positioned(left: 140, bottom: 28, child: pin('K', 'Kalu')),
          ],
        ),
      ),
    );
  }
}

class _DogUpdatesPreview extends StatelessWidget {
  const _DogUpdatesPreview();

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    Widget row(Color dot, String title, String body, String time) => Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: t.paper,
            border: Border.all(color: t.rule),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 5, right: 10),
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dot,
                    border: Border.all(color: t.ink),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: text.labelLarge),
                    const SizedBox(height: 2),
                    Text(body,
                        style: text.bodySmall?.copyWith(color: t.inkMuted)),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text(time, style: text.labelSmall?.copyWith(color: t.inkMuted)),
            ],
          ),
        );

    return PencilBorder(
      seed: 'intro-updates',
      shape: PencilShape.rect,
      color: t.ink,
      radius: 4,
      fill: t.raised,
      padding: const EdgeInsets.all(14),
      child: SizedBox(
        width: 272,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('WHAT YOU’D GET',
                style: text.labelSmall?.copyWith(color: t.inkMuted)),
            const SizedBox(height: 10),
            row(t.tomato, 'New dog on 12th Main',
                'Someone added Biscuit near your usual area.', '2m'),
            const SizedBox(height: 8),
            row(t.mint, 'Update on Kalu',
                '“Fed and asleep outside the metro gate.”', '1h'),
            const SizedBox(height: 8),
            row(t.highlighter, 'Weekly pack recap',
                '3 dogs spotted near Indiranagar this week.', 'Mon'),
          ],
        ),
      ),
    );
  }
}
