import 'package:flutter/material.dart';

import '../../../core/format/text_limits.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/field_name.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/notebook/notebook_paper.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../data/map/map_pin.dart';
import '../../comments/application/comment_filter.dart';
import '../data/place_namer.dart';

const kPlaceWordsTitle = 'What is this place called?';

/// Under the title. A pet's place may be a home.
String placeWordsNote(DogKind kind) => kind == DogKind.pet
    ? 'Only the words change. The pin stays where it is. Everyone can read '
        'them, so leave out your street and house number.'
    : 'Only the words change. The pin stays where it is. Everyone can read '
        'them.';

const kPlaceWordsRefused =
    'There are words we don’t allow in this name. Please change them.';

/// Real places are called Bhangi Colony, Chamar Mohalla and Lund, as the
/// server knows too (`place_blocked`).
final _placeWords = RegExp(r'\b(bhangi|chamar|lund)\b|भंगी|चमार',
    caseSensitive: false);

/// Whether a place can't be called [words] in public.
bool placeIsBlocked(String words) =>
    commentIsBlocked(words.replaceAll(_placeWords, ' '));

/// Asks for the words of a place and leaves its pin alone. Null when closed
/// without saving.
Future<PlaceWords?> showPlaceWordsSheet(
  BuildContext context, {
  required DogKind kind,
  String area = '',
  String city = '',
}) =>
    showModalBottomSheet<PlaceWords>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => NotebookPaper(
        radius: sheetRadius,
        child: PlaceWordsSheet(kind: kind, area: area, city: city),
      ),
    );

class PlaceWordsSheet extends StatefulWidget {
  const PlaceWordsSheet(
      {super.key, required this.kind, this.area = '', this.city = ''});

  final DogKind kind;
  final String area;
  final String city;

  @override
  State<PlaceWordsSheet> createState() => _PlaceWordsSheetState();
}

class _PlaceWordsSheetState extends State<PlaceWordsSheet> {
  late final _area = TextEditingController(text: widget.area);
  late final _city = TextEditingController(text: widget.city);
  String? _error;

  @override
  void dispose() {
    _area.dispose();
    _city.dispose();
    super.dispose();
  }

  void _save() {
    final area = _area.text.trim(), city = _city.text.trim();
    if (area.isEmpty) return;
    if (placeIsBlocked(area) || placeIsBlocked(city)) {
      Haptics.warning();
      setState(() => _error = kPlaceWordsRefused);
      return;
    }
    Haptics.light();
    Navigator.of(context).pop((area: area, city: city));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    Widget field(String name, TextEditingController c, Key key,
            {required bool last}) =>
        FieldName(name, hintedBy: c, child: TextField(
          key: key,
          controller: c,
          autofocus: !last,
          textCapitalization: TextCapitalization.words,
          textInputAction: last ? TextInputAction.done : TextInputAction.next,
          inputFormatters: const [RuneLimitFormatter(kMaxPlaceLength)],
          decoration: InputDecoration(hintText: name),
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: last ? (_) => _save() : null,
        ));
    // The keyboard's height stays outside the scroll view, so that at the
    // largest text the field somebody types in is scrolled above it.
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Heading(Text(kPlaceWordsTitle, style: text.headlineSmall)),
          const SizedBox(height: 8),
          Text(placeWordsNote(widget.kind),
              key: const Key('place-words-note'),
              style: text.bodySmall?.copyWith(color: t.inkMuted)),
          const SizedBox(height: 16),
          field('Area or street', _area, const Key('place-words-area'),
              last: false),
          const SizedBox(height: 12),
          field('Town or city', _city, const Key('place-words-city'),
              last: true),
          if (_error case final e?) ...[
            const SizedBox(height: 8),
            Announced(Text(e,
                key: const Key('place-words-error'),
                style: text.bodySmall?.copyWith(color: t.tomatoInk))),
          ],
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 50),
            child: FilledButton(
              key: const Key('place-words-save'),
              onPressed: _area.text.trim().isEmpty ? null : _save,
              child: const Text('Save'),
            ),
          ),
        ],
      ),
      ),
    );
  }
}
