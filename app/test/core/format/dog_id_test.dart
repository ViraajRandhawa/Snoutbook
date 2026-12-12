import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/format/dog_id.dart';

void main() {
  test('shows the first six characters in upper case', () {
    expect(dogIdShort('k7qm2xYp9Zabc123'), 'K7QM2X');
  });

  test('an ID of six characters or fewer is shown whole, upper-cased', () {
    expect(dogIdShort('k7qm2x'), 'K7QM2X');
    expect(dogIdShort('abc'), 'ABC');
    expect(dogIdShort(''), '');
  });

  test('the helper never changes the stored ID', () {
    const id = 'k7qm2xYp9Zabc123';
    dogIdShort(id);
    expect(id, 'k7qm2xYp9Zabc123');
  });
}
