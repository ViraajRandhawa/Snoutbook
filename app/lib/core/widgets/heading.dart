import 'package:flutter/widgets.dart';

/// A title a screen reader can jump to (VoiceOver's rotor, TalkBack's
/// headings). It looks the same.
///
/// In a column with other words, put a [ReadApart] round the column: they
/// would otherwise be read before the title.
class Heading extends StatelessWidget {
  const Heading(this.child, {super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Semantics(container: true, header: true, child: child);
}

/// Has a screen reader read what is in [child] one thing at a time, top to
/// bottom. Words that share a column are otherwise one long sentence.
class ReadApart extends StatelessWidget {
  const ReadApart({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Semantics(container: true, explicitChildNodes: true, child: child);
}
