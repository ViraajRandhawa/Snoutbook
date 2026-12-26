import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/features/dog_profile/presentation/photo_editor.dart';
import 'package:pawid/features/dog_profile/presentation/remove_dog.dart';

import 'fakes/small_phone.dart';

const _dog = Dog(
  id: 'd1',
  name: 'Moti',
  status: 'active',
  sex: 'unknown',
  ageBand: 'adult',
  earNotch: 'unsure',
  collar: 'unsure',
  temperamentTags: [],
  registeredBy: 'owner',
);

void main() {
  testWidgets('delete: what to type is whole at the largest text (sb52)',
      (tester) async {
    smallPhoneLargestText(tester);
    await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(), home: const DeleteDogDialog(dog: _dog)));
    await tester.pumpAndSettle();
    expectWhole(tester, 'Type Moti to confirm');
    final semantics = tester.ensureSemantics();
    expect(
        tester.getSemantics(find.byType(EditableText)).label,
        contains('Type Moti to confirm'));
    semantics.dispose();
  });

  final dialogs = <String, Widget>{
    'archive': const ArchiveDogDialog(dog: _dog),
    'delete': const DeleteDogDialog(dog: _dog),
    'remove a photo': const RemovePhotoDialog(dogName: 'Moti', isKey: true),
  };
  for (final MapEntry(key: what, value: dialog) in dialogs.entries) {
    testWidgets('$what: both buttons are on the screen at the largest text '
        '(sb52)', (tester) async {
      smallPhoneLargestText(tester);
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
                context: context, builder: (_) => dialog),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final buttons = find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(TextButton));
      expect(buttons, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        final r = tester.getRect(buttons.at(i));
        expect(r.top, greaterThanOrEqualTo(0));
        expect(r.bottom, lessThanOrEqualTo(568));
      }
    });
  }
}
