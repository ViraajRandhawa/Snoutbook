import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/main.dart';

void main() {
  testWidgets('boots to the PawID placeholder gate', (tester) async {
    await tester.pumpWidget(const PawIdApp());

    expect(find.text('PawID'), findsOneWidget);
  });
}
