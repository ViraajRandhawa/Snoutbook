import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/push/push_repository.dart';
import '../application/intro_seen.dart';

/// One page of the intro.
typedef IntroPage = ({IconData icon, String title, String body});

/// The intro's pages, in order.
final kIntroPages = <IntroPage>[
  (
    icon: PhosphorIcons.dog(),
    title: 'A notebook for street dogs',
    body: 'Give each dog on your street a page with its name, photos and the '
        'area it lives in.',
  ),
  (
    icon: PhosphorIcons.scan(),
    title: 'Point at a dog',
    body: 'Scan a dog’s face, then pick it from the dogs nearby. Not there? '
        'Add it as a new dog.',
  ),
  (
    icon: PhosphorIcons.mapTrifold(),
    title: 'Look around first',
    body: 'Anyone can browse the map. To scan, add a dog or comment, you need '
        'an account. You must be 18 or over.',
  ),
];

/// The first-run intro (sb40): a few pages on what Snoutbook is and what to do
/// first, shown once per install at a signed-out launch. Skip or the last
/// page's button ends it for good, and the router takes over from '/'.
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

  Future<void> _done() async {
    // Ask for notification permission once, during first-launch onboarding,
    // nowhere else (T6).
    try {
      final repo = ref.read(pushRepositoryProvider);
      if (repo != null && await repo.canAsk()) {
        await repo.requestPermission();
      }
    } on Object {
      // Best-effort: never block finishing onboarding.
    }
    await ref.read(introSeenProvider.notifier).done();
    if (mounted) context.go('/');
  }

  Future<void> _next() async {
    if (_at == kIntroPages.length - 1) return _done();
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
    final last = _at == kIntroPages.length - 1;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: Visibility(
                    visible: !last,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: TextButton(
                      key: const Key('intro-skip'),
                      onPressed: _done,
                      child: const Text('Skip'),
                    ),
                  ),
                ),
                Expanded(
                  child: PageView(
                    controller: _pages,
                    onPageChanged: (i) => setState(() => _at = i),
                    children: [
                      for (final p in kIntroPages)
                        _Page(page: p, theme: theme, t: t),
                    ],
                  ),
                ),
                Semantics(
                  label: 'Page ${_at + 1} of ${kIntroPages.length}',
                  excludeSemantics: true,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < kIntroPages.length; i++)
                        Container(
                          width: 8,
                          height: 8,
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i == _at
                                ? t.ink
                                : t.inkMuted.withValues(alpha: 0.35),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      32, AppSpace.l, 32, AppSpace.l),
                  child: FilledButton(
                    key: const Key('intro-next'),
                    onPressed: _next,
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48)),
                    child: Text(last ? 'Get started' : 'Next'),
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

class _Page extends StatelessWidget {
  const _Page({required this.page, required this.theme, required this.t});

  final IntroPage page;
  final ThemeData theme;
  final SnoutTokens t;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding:
          const EdgeInsets.symmetric(horizontal: 32, vertical: AppSpace.xl),
      children: [
        const SizedBox(height: AppSpace.xl),
        Center(
          child: ExcludeSemantics(
            child: Icon(page.icon, size: 64, color: t.ink),
          ),
        ),
        const SizedBox(height: AppSpace.l),
        Semantics(
          header: true,
          child: Text(page.title,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineMedium),
        ),
        const SizedBox(height: AppSpace.m),
        Text(page.body,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(color: t.inkMuted)),
      ],
    );
  }
}
