import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../data/breeds/breed_labels.dart';
import '../theme/snout_tokens.dart';
import '../theme/app_theme.dart';
import 'skeleton.dart';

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
    this.photosUsed,
  });

  /// The currently chosen label, or null when nothing has been picked.
  final String? value;
  final ValueChanged<String> onChanged;

  /// What the AI proposed, if anything — used only to caption the field.
  final String? suggestedLabel;

  /// True while the estimate is in flight. The field stays usable throughout:
  /// someone who already knows the breed should never wait for a guess.
  final bool loading;

  /// How many photos the estimate actually used, for the honest caption.
  final int? photosUsed;

  bool get _showingSuggestion =>
      value != null && suggestedLabel != null && value == suggestedLabel;

  Future<void> _pick(BuildContext context) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _BreedPicker(selected: value),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final caption = switch ((loading, _showingSuggestion, value)) {
      (true, _, _) => 'Looking at your photos…',
      (_, true, _) when photosUsed != null =>
        'Guessed from ${photosUsed == 1 ? "1 photo" : "$photosUsed photos"}. '
            'Change it if it’s wrong.',
      (_, true, _) => 'Guessed from the photos. Change it if it’s wrong.',
      (_, _, null) => 'Optional. Helps tell similar dogs apart.',
      _ => null,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('BREED',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: context.snout.inkMuted)),
            if (loading) ...[
              const SizedBox(width: 8),
              const SkeletonBlock(width: 56, height: 12, radius: 6),
            ],
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => _pick(context),
          style: OutlinedButton.styleFrom(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            minimumSize: const Size.fromHeight(0),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  // The estimate voice at the seam (breed-knowledge-base.md
                  // editorial rule 4) — never a bare breed name for a guess.
                  value == null
                      ? 'Choose a breed'
                      : (_showingSuggestion
                          ? 'Looks mostly ${breedDisplayName(value)}'
                          : breedDisplayName(value)),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: value == null ? context.snout.inkMuted : null,
                  ),
                ),
              ),
              Icon(PhosphorIcons.caretDown(), color: context.snout.inkMuted),
            ],
          ),
        ),
        if (caption != null) ...[
          const SizedBox(height: 6),
          Text(
            caption,
            style: theme.textTheme.bodySmall?.copyWith(color: context.snout.inkMuted),
          ),
        ],
      ],
    );
  }
}

class _BreedPicker extends StatefulWidget {
  const _BreedPicker({this.selected});

  final String? selected;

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

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      builder: (context, scrollController) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Breed', style: theme.textTheme.headlineMedium),
                const SizedBox(height: 4),
                Text(
                  'A best guess is fine.',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: context.snout.inkMuted),
                ),
                const SizedBox(height: AppSpace.m),
                TextField(
                  autofocus: false,
                  decoration: InputDecoration(
                    prefixIcon: Icon(PhosphorIcons.magnifyingGlass()),
                    hintText: 'Search breeds',
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ],
            ),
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
                    controller: scrollController,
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
      ),
    );
  }
}
