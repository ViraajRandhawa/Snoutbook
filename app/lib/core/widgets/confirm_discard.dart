import 'package:flutter/cupertino.dart';

/// Asks [title] before something the person made is thrown away: true to
/// throw it away.
Future<bool> confirmDiscard(
  BuildContext context, {
  required String title,
  required String keep,
  String discard = 'Discard',
}) async {
  final yes = await showCupertinoDialog<bool>(
    context: context,
    builder: (context) => CupertinoAlertDialog(
      title: Text(title),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(context, false),
          child: Text(keep),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(context, true),
          child: Text(discard),
        ),
      ],
    ),
  );
  return yes ?? false;
}
