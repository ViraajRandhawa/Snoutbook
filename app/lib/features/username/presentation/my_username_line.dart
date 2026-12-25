import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/snout_tokens.dart';
import '../application/usernames.dart';
import 'username_sheet.dart';

/// Under the name on You: "@priya_k", or a "Pick a username" link for
/// someone without one. Nothing while loading, offline, or without
/// usernames (Firebase).
class MyUsernameLine extends ConsumerWidget {
  const MyUsernameLine({super.key, required this.uid, this.displayName});

  final String uid;

  /// For the suggestion when they pick one.
  final String? displayName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final mine = ref.watch(myUsernameProvider).value;
    if (mine == null) return const SizedBox.shrink();
    final name = mine.username;
    void change() => unawaited(showUsernameSheet(
          context,
          uid: uid,
          prefill: name == null ? suggestUsername(displayName) : '',
          current: name == null ? null : mine,
        ));
    return Semantics(
      button: true,
      label: name == null ? 'Pick a username' : 'Your username, $name. Change',
      onTap: change,
      excludeSemantics: true,
      child: InkWell(
        key: Key(name == null ? 'you-pick-username' : 'you-username'),
        onTap: change,
        child: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            name == null ? 'Pick a username' : '@$name',
            style: text.titleSmall?.copyWith(
              color: name == null ? t.highlighterInk : t.inkMuted,
              decoration: name == null ? TextDecoration.underline : null,
            ),
          ),
        ),
      ),
    );
  }
}
