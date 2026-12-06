import 'package:flutter/material.dart';

import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/notebook/pencil.dart';

// How a dog's photos show they swipe (round 9, R9-6). Vortex opened a dog's
// sheet and couldn't tell there were more photos. Four cues, no words: the
// next print peeks at the edge, page dots under the print, a small "1/4",
// and a one-time nudge (in the gallery). With Reduce Motion: no nudge, and
// the dots and count still say it.

/// The gallery's height: a 3:4 print with its mount, tape and shadow.
const double kGalleryHeight = 340;

/// Room around a print on its own: as everywhere else ([TapedPhoto]).
const EdgeInsets kPrintPadding = EdgeInsets.all(20);

/// Room around a print with neighbours: less at the sides, so a landscape
/// print keeps its size on a narrower page. The tape and the -1.5° turn
/// need the 20 pt above and below, and 10 pt at the sides.
const EdgeInsets kPeekPrintPadding =
    EdgeInsets.symmetric(horizontal: 10, vertical: 20);

/// How much of the next print shows at the edge, at its narrowest (a
/// portrait print). A landscape one, wider, shows more.
const double kPeek = 28;

/// How far the nudge slides the print, as a share of a page.
const double kNudgeReach = 0.16;

/// The narrowest print: a 3:4 photo at the gallery's height, in its 6 pt
/// mount.
const double _narrowPrint = (kGalleryHeight - 40 - 12) * 3 / 4 + 12;

/// The page's share of [width] for [count] photos. One photo has the whole
/// width. More: the page is narrower, by as much as puts a portrait print's
/// neighbour [kPeek] inside the edge; never narrower than a portrait print
/// with its padding.
double photoPageFraction(double width, int count) {
  if (count < 2 || width <= 0) return 1;
  final page = width / 2 + _narrowPrint / 2 - kPeek;
  final least = _narrowPrint + kPeekPrintPadding.horizontal;
  if (width <= least) return 1;
  return (page.clamp(least, width) / width).toDouble();
}

/// Page dots and the count under the print, in pencil (round 9, R9-10):
/// the other photos are small single-pass rings in the muted ink, the one
/// you are on a short loop filled with ink; then "1/4" in the mono label
/// face, plain text. A dot takes you to its photo. VoiceOver hears "Photo 1
/// of 4" and can swipe up and down through them.
class PhotoPageCues extends StatelessWidget {
  const PhotoPageCues({
    required this.count,
    required this.page,
    required this.onSelect,
    this.seed = 'photos',
    super.key,
  });

  final int count;
  final int page;
  final ValueChanged<int> onSelect;

  /// Seeds the pencil (the dog's id): each dot keeps its own wobble.
  final Object seed;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration =
        reduce ? Duration.zero : const Duration(milliseconds: 220);
    return Semantics(
      container: true,
      label: 'Photo ${page + 1} of $count',
      hint: 'Swipe for more photos',
      onIncrease: page < count - 1 ? () => onSelect(page + 1) : null,
      onDecrease: page > 0 ? () => onSelect(page - 1) : null,
      child: ExcludeSemantics(
        child: Row(
          key: const Key('photo-cues'),
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < count; i++)
              GestureDetector(
                key: Key('photo-dot-$i'),
                behavior: HitTestBehavior.opaque,
                onTap: i == page ? null : () => onSelect(i),
                // A 44 pt tall target (HIG) around a dot of about 6 pt.
                child: SizedBox(
                  height: 44,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Center(
                      child: AnimatedContainer(
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        // The stroke sits 1.5 × its width inside the box:
                        // a ring about 6 pt across, a loop about 15 × 6.
                        width: i == page ? 20 : 10,
                        height: i == page ? 11 : 10,
                        child: CustomPaint(
                          painter: i == page
                              ? PencilPainter(
                                  seed: '$seed-dot-$i',
                                  color: t.ink,
                                  shape: PencilShape.stadium,
                                  fill: t.ink,
                                )
                              : PencilPainter(
                                  seed: '$seed-dot-$i',
                                  color: t.inkMuted,
                                  width: 1.3,
                                  passes: 1,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(width: 10),
            Text(
              '${page + 1}/$count',
              key: const Key('photo-count'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: t.inkMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
