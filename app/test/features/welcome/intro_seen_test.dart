import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/welcome/application/intro_seen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('a new install has not seen the intro', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await readIntroSeen(), isFalse);
  });

  test('done() stores it, so the next launch reads it as seen', () async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer(
        overrides: [introSeenProvider.overrideWith(() => IntroSeen(false))]);
    addTearDown(c.dispose);
    expect(c.read(introSeenProvider), isFalse);
    await c.read(introSeenProvider.notifier).done();
    expect(c.read(introSeenProvider), isTrue);
    expect(await readIntroSeen(), isTrue);
  });

  test('without main()\'s override it counts as seen', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(introSeenProvider), isTrue);
  });
}
