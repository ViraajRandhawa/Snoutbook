import 'package:flutter/widgets.dart';

/// Gives a text field with no label of its own a name for VoiceOver, TalkBack
/// and Voice Control. A hint is read only while the field is empty, so without
/// this a filled-in field has no name.
class FieldName extends StatelessWidget {
  const FieldName(this.name, {super.key, this.hintedBy, required this.child});

  final String name;

  /// The field's controller when its hint is already [name]: then the name is
  /// added once the hint has gone, not said twice.
  final TextEditingController? hintedBy;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final typed = hintedBy;
    if (typed == null) return Semantics(container: true, label: name, child: child);
    return ListenableBuilder(
      listenable: typed,
      builder: (_, child) => Semantics(
        container: true,
        label: typed.text.isEmpty ? null : name,
        child: child,
      ),
      child: child,
    );
  }
}
