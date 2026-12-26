import 'package:flutter/material.dart';

import '../theme/snout_tokens.dart';
import 'announced.dart';
import 'busy.dart';
import 'heading.dart';

/// Quiet [words] about a part of a page that couldn't be read, with a Try
/// again in line under them.
class NotLoaded extends StatelessWidget {
  const NotLoaded(this.words,
      {super.key, required this.retryKey, required this.onRetry});

  final String words;
  final Key retryKey;

  /// Null turns the button off.
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) => ReadApart(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Announced(Text(words,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: context.snout.inkMuted))),
          AsyncButton.text(
            buttonKey: retryKey,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              alignment: AlignmentDirectional.centerStart,
            ),
            onPressed: onRetry,
            child: const Text('Try again'),
          ),
        ],
      ));
}
