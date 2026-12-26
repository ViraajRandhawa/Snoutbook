import 'package:flutter/widgets.dart';

/// Whether the phone's text is set so large that two things on one line should
/// stand under each other instead. Asked of small text: Android 14 and later
/// leave large text as it is.
bool largeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 15;

/// The label inside a text field. A field gives it one line and would
/// end it in "…"; this makes the words as much smaller as they need to be.
class FieldWords extends StatelessWidget {
  const FieldWords(this.words, {super.key});

  final String words;

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text(words),
      );
}
