import 'package:flutter/material.dart';
import 'large_text.dart';
import '../icons/phosphor_icons.dart';

import '../../data/breeds/breed_labels.dart';
import '../theme/snout_tokens.dart';
import '../theme/app_theme.dart';
import 'heading.dart';
import 'skeleton.dart';
import 'spring_sheet.dart';

/// The editable breed field (F-009), shared by the registration wizard's
/// details step and the profile's edit sheet.
///
/// Three product rules are built into this widget rather than left to callers:
///
///  1. **It is a suggestion, not an answer.** When the value came from the AI
///     the field says so, in the estimate voice the knowledge base mandates
///     ("Looks mostly…"). A pre-filled field that looked authored by the person
///     would quietly turn a guess into their testimony.
///  2. **It is always editable and always skippable.** The person standing in
///     front of the dog outranks a classifier that has never been trained on a
///     Pariah dog, and "I don't know" is a legitimate answer — `mixed` is in
///     the list for exactly that.
///  3. **It is a vocabulary, not free text.** The label joins to the knowledge
///     content and to the scan's soft re-rank; a typed string would break both
///     silently ([kBreedDisplayNames]).
class BreedField extends StatelessWidget {
  const BreedField({
    super.key,
    required this.value,
    required this.onChanged,
    this.suggestedLabel,
    this.loading = false,
  });

  /// The currently chosen label, or null when nothing has been picked.
  final String? value;
  final ValueChanged<String> onChanged;

  /// What the AI proposed, if anything: the value shows `GUESS` while it is this.
  final String? suggestedLabel;

  /// True while the estimate is in flight. The field stays usable throughout:
  /// someone who already knows the breed should never wait for a guess.
  final bool loading;


  bool get _showingSuggestion =>
      value != null && suggestedLabel != null && value == suggestedLabel;

  Future<void> _pick(BuildContext context) async {
    final picked = await showSpringSheet<String>(
      context: context,
      heightFactor: 0.8,
      builder: (context, scroll) =>
          _BreedPicker(selected: value, scroll: scroll),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final v = value;
    final large = largeText(context);
    final name = Text('Breed', style: theme.textTheme.bodyLarge);
    final breed = loading && v == null
        ? Align(
            alignment: large ? Alignment.centerLeft : Alignment.centerRight,
            child: const SkeletonBlock(width: 96, height: 14, radius: 7),
          )
        : Text(
            v == null ? 'Choose a breed' : breedDisplayName(v),
            textAlign: large ? TextAlign.start : TextAlign.end,
            overflow: large ? null : TextOverflow.ellipsis,
            style: theme.textTheme.bodyLarge
                ?.copyWith(color: v == null ? t.inkMuted : t.ink),
          );
    // One row (round 8, spec §3.4): `Breed`, the value, and a mono `GUESS`
    // tag while the value is the AI's guess (the estimate voice at the seam,
    // breed-knowledge-base.md editorial rule 4). No caption sentences.
    return Semantics(
      button: true,
      child: InkWell(
        key: const Key('breed-row'),
        onTap: () => _pick(context),
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              if (!large) ...[name, const SizedBox(width: 12)],
              Expanded(
                child: large
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [name, breed],
                      )
                    : breed,
              ),
              if (_showingSuggestion) ...[
                const SizedBox(width: 8),
                Container(
                  key: const Key('breed-guess'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    border: Border.all(color: t.inkMuted),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text('GUESS',
                      style: theme.textTheme.labelSmall
                          ?.copyWith(fontSize: 10, color: t.inkMuted)),
                ),
              ],
              const SizedBox(width: 4),
              Icon(PhosphorIcons.caretRight(), size: 18, color: t.inkMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _BreedPicker extends StatefulWidget {
  const _BreedPicker({required this.scroll, this.selected});

  final String? selected;
  final ScrollController scroll;

  @override
  State<_BreedPicker> createState() => _BreedPickerState();
}

class _BreedPickerState extends State<_BreedPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final needle = _query.trim().toLowerCase();
    final entries = [
      for (final entry in kBreedDisplayNames.entries)
        if (needle.isEmpty || entry.value.toLowerCase().contains(needle)) entry,
    ];

    return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: ReadApart(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Heading(Text('Breed', style: theme.textTheme.headlineMedium)),
                const SizedBox(height: 4),
                Text(
                  'A best guess is fine.',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: context.snout.inkMuted),
                ),
                const SizedBox(height: AppSpace.m),
                Semantics(
                  container: true,
                  // The hint says it while the field is empty.
                  label: _query.isEmpty ? null : 'Search breeds',
                  child: TextField(
                  autofocus: false,
                  decoration: InputDecoration(
                    prefixIcon: Icon(PhosphorIcons.magnifyingGlass()),
                    hintText: 'Search breeds',
                  ),
                  onChanged: (v) => setState(() => _query = v),
                )),
              ],
            )),
          ),
          Expanded(
            child: entries.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'No breed by that name. Try “Mixed / unsure”.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: context.snout.inkMuted),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: widget.scroll,
                    itemCount: entries.length,
                    itemBuilder: (context, i) {
                      final entry = entries[i];
                      final selected = entry.key == widget.selected;
                      return ListTile(
                        title: Text(entry.value),
                        trailing: selected
                            ? Icon(PhosphorIcons.check(),
                                color: context.snout.greenInk)
                            : null,
                        selected: selected,
                        onTap: () => Navigator.of(context).pop(entry.key),
                      );
                    },
                  ),
          ),
        ],
    );
  }
}
