import 'package:flutter/material.dart';

import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/large_title_scaffold.dart';
import '../../../data/board/pack_board.dart' show levels;

/// The About pages under Settings (spec 3.8). The paragraphs are the ones the
/// old Settings page and pack board carried, word for word, now one topic a
/// page; only "below" became "in Settings" where the switch moved.
enum AboutTopic {
  map('map', 'How the map works'),
  points('points', 'How points work'),
  photos('photos', 'Scans and your photos'),
  safety('safety', 'Safety tips');

  const AboutTopic(this.slug, this.title);

  final String slug;
  final String title;

  static AboutTopic? bySlug(String slug) {
    for (final t in values) {
      if (t.slug == slug) return t;
    }
    return null;
  }

  List<String> get paragraphs => switch (this) {
        AboutTopic.map => const [
            'On the map, a dog shows at the spot its person picks, with a '
                '100 m circle around it (a pet only if you choose; you can pin '
                'a park instead). Photos lose their location data on your '
                'phone before upload.',
          ],
        AboutTopic.points => [
            'Add a dog: 10 points, for up to 20 dogs a day. Meet a dog someone '
                'else added: 5 points, and 10 more if you’re the first person '
                'to meet it. Someone new meets a dog you added: 3 points for '
                'you. Each dog counts once per person.',
            'Resets Monday. Only dogs that are still on Snoutbook count.',
            'The dog board counts scans. Each person counts once a day per dog.',
            'Levels: ${[
              for (final l in levels) '${l.name} from ${l.from}',
            ].join(', ')} points.',
            'Everyone on the board shows by their name; change yours on the '
                'You tab.',
          ],
        AboutTopic.photos => const [
            'We never keep your exact location. A scan sends only a rough 5 km '
                'area, which isn’t stored. To check your pick, a record of the '
                'dogs the scan offered is kept for 24 hours and deleted within '
                'about a day after that. It shows roughly where you scanned, '
                'and no other user sees it. The scan photo isn’t kept unless '
                'you pick a dog: then the part with the dog is kept until the '
                'pick is checked, and a checked photo stays to teach Snoutbook '
                'unless you turn that off in Settings, under Scans, for this '
                'account on this phone (Privacy Policy, sections 5 and 7).',
            // Round 8 (Vortex, 2026-12-05): the first pick's note, word for
            // word, now that a tap on a dog is the pick.
            'We keep your pick, and this crop of the dog until Snoutbook has '
                'checked it. A checked photo then stays to teach Snoutbook to '
                'recognise dogs, unless you turn that off in Settings, under '
                'Scans. You can turn it off later in Settings too, for the '
                'picks you make after that. The dog’s owner never sees who '
                'picked. It’s never sold or used for ads.',
          ],
        // KEPT ON PURPOSE when the "unvalidated AI" banner was removed for
        // release (2026-08-01): a *safety* notice about rabies and dogs that
        // bite when startled. Every fact in it stays true after launch, and it
        // answers Apple's and Google's health-and-safety review questions.
        AboutTopic.safety => const [
            'The tips in Snoutbook are general guidance, not veterinary or '
                'medical advice. Please give a dog space if they’re eating, '
                'sleeping, hurt or with puppies. If you’re bitten or scratched, '
                'wash the wound well and go to an anti-rabies clinic or a doctor '
                'straight away.',
          ],
      };
}

/// One About topic, by its slug (`/settings/about/:page`).
class AboutPage extends StatelessWidget {
  const AboutPage({super.key, required this.page});

  final String page;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final topic = AboutTopic.bySlug(page);
    return LargeTitleScaffold(
      title: topic?.title ?? 'About',
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
          sliver: SliverList.list(
            children: [
              for (final p in topic?.paragraphs ?? const ['Nothing here.'])
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Text(p, style: text.bodyLarge?.copyWith(color: t.ink)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
