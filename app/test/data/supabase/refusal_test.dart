import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/supabase/refusal.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

PostgrestException pg(String code, String message) =>
    PostgrestException(message: message, code: code);

void main() {
  test('every refusal Add and Edit can meet has its own words (H3)', () {
    final cases = {
      pg('42501', 'sign in first'): 'signed out',
      pg('42501', 'not your dog'): 'didn’t allow',
      pg('42501', 'no open scan'): 'Scan again',
      pg('PGRST301', 'JWT expired'): 'signed out',
      pg('P0429', 'too many photos'): 'all the photos it can have',
      pg('P0429', 'daily limit reached for dogs'): 'as many dogs',
      pg('P0429', 'daily limit reached for answers'): 'today’s limit',
      pg('23514', 'new row violates check constraint "dogs_area_label_check"'):
          'Shorten',
      pg('23514', 'words not allowed'): 'words we don’t allow',
      pg('23505', 'dog exists'): 'already added',
      pg('23503', 'photo abc was not uploaded'): 'didn’t reach',
      pg('23503', 'no such dog'): 'isn’t on Snoutbook',
    };
    cases.forEach((e, words) {
      expect(refusalOf(e)?.message, contains(words), reason: '${e.code} ${e.message}');
    });
  });

  test('only a photo that never arrived is worth the same tap again', () {
    expect(refusalOf(pg('23503', 'photo x was not uploaded'))!.retry, isTrue);
    expect(refusalOf(pg('P0429', 'too many photos'))!.retry, isFalse);
    expect(refusalOf(pg('23514', 'bad'))!.retry, isFalse);
  });

  test('the photo filter keeps its own message', () {
    expect(refusalOf(const PhotoNotAllowedException())!.message,
        const PhotoNotAllowedException().message);
    expect(refusalOf(const KeyPhotoInReviewException())!.message,
        contains('quick review'));
  });

  test('anything else is no refusal: the screen says "connection"', () {
    expect(refusalOf(Exception('offline')), isNull);
    expect(refusalOf(const AiClientException('Network error')), isNull);
    expect(refusalOf(pg('08006', 'connection failure')), isNull);
    expect(refusalOf(pg('23505', 'duplicate key value')), isNull);
  });
}
