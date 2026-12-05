import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/camera/dog_presence.dart';

Duration ms(int v) => Duration(milliseconds: v);

void main() {
  late DogPresence p;
  setUp(() => p = DogPresence());

  test('starts with "No dog yet"', () {
    expect(p.dogInFrame, isFalse);
  });

  test('turns on at the first frame with a big enough dog', () {
    expect(p.frame(dogArea: 0.25, at: ms(0)), isTrue);
    expect(p.dogInFrame, isTrue);
  });

  test('a dog under 10% of the frame does not count', () {
    expect(p.frame(dogArea: 0.09, at: ms(0)), isFalse);
    expect(p.dogInFrame, isFalse);
    expect(p.frame(dogArea: 0.10, at: ms(200)), isTrue);
  });

  test('holds "Dog in frame" through misses shorter than 300 ms', () {
    p.frame(dogArea: 0.3, at: ms(1000));
    p.frame(dogArea: 0.3, at: ms(1180));
    expect(p.frame(dogArea: 0, at: ms(1360)), isFalse);
    expect(p.dogInFrame, isTrue);
    p.frame(dogArea: 0.3, at: ms(1540));
    expect(p.frame(dogArea: 0, at: ms(1720)), isFalse);
    expect(p.dogInFrame, isTrue);
  });

  test('lets go 300 ms after the last dog', () {
    p.frame(dogArea: 0.3, at: ms(1000));
    expect(p.frame(dogArea: 0, at: ms(1200)), isFalse);
    expect(p.frame(dogArea: 0, at: ms(1299)), isFalse);
    expect(p.frame(dogArea: 0, at: ms(1300)), isTrue);
    expect(p.dogInFrame, isFalse);
  });

  test('tick lets go when frames stop arriving', () {
    p.frame(dogArea: 0.3, at: ms(0));
    expect(p.tick(ms(100)), isFalse);
    expect(p.tick(ms(350)), isTrue);
    expect(p.dogInFrame, isFalse);
  });

  test('never flips twice within 300 ms', () {
    p.frame(dogArea: 0.3, at: ms(1000)); // on
    // Off is allowed 300 ms after the last dog, which is also >= the dwell.
    expect(p.frame(dogArea: 0, at: ms(1300)), isTrue); // off
    // A dog straight back is held until the dwell since the last flip ends.
    expect(p.frame(dogArea: 0.3, at: ms(1400)), isFalse);
    expect(p.dogInFrame, isFalse);
    expect(p.frame(dogArea: 0.3, at: ms(1600)), isTrue);
    expect(p.dogInFrame, isTrue);
  });

  test('a held "on" still turns on after the dwell even if the dog left', () {
    // Dog at 1400 was held; by 1600 it is 200 ms old, still recent: show it.
    p.frame(dogArea: 0.3, at: ms(1000));
    p.frame(dogArea: 0, at: ms(1300));
    p.frame(dogArea: 0.3, at: ms(1400));
    expect(p.frame(dogArea: 0, at: ms(1600)), isTrue);
    expect(p.dogInFrame, isTrue);
    expect(p.tick(ms(1700)), isFalse, reason: 'dwell since the flip at 1600');
    expect(p.tick(ms(1900)), isTrue);
  });

  test('reset forgets everything', () {
    p.frame(dogArea: 0.3, at: ms(0));
    p.reset();
    expect(p.dogInFrame, isFalse);
    expect(p.frame(dogArea: 0.3, at: ms(10)), isTrue);
  });
}
