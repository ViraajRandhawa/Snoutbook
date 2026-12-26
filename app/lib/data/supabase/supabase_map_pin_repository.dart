import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../ai_client/ai_client.dart';
import '../dogs/dog.dart';
import '../dogs/dog_repository.dart';
import '../map/map_pin.dart';
import '../map/map_pin_repository.dart';
import 'rows.dart';
import 'supabase_dog_repository.dart';

/// `map_pins` (ADR-0049). A pin's kind and name are copied from the dog by
/// a trigger, which also moves seen_at to the server's time on a new place.
class SupabaseMapPinRepository implements MapPinRepository {
  SupabaseMapPinRepository(this._db, this._aiClient);
  final sb.SupabaseClient _db;

  /// Vouches for a thumbnail before it is written (ADR-0052).
  final AiClient _aiClient;

  /// The columns [pin] reads.
  static const _pinColumns = 'dog_id, cell, kind, name, thumb, seen_at';

  /// The same, for [_active]: an archived dog keeps its pin and its owner may
  /// read it, but it is off everyone's map, theirs too.
  static const _activeColumns = '$_pinColumns, dogs!inner(status)';
  static const _active = 'dogs.status';

  static MapPin? pin(Map<String, dynamic> r) => MapPin.fromMap(r['dog_id'] as String, camelKeys(r));

  @override
  Future<List<MapPin>> pinsIn(String prefix) async {
    final rows = await _db
        .from('map_pins')
        .select(_activeColumns)
        .eq(_active, 'active')
        .gte('cell', prefix)
        .lt('cell', '$prefix{')
        .limit(MapPinRepository.queryLimit);
    return [for (final r in rows) ?pin(r)];
  }

  @override
  Future<List<MapPin>> allPinsIn(String prefix) async {
    final pins = <MapPin>[];
    const n = MapPinRepository.queryLimit;
    for (var page = 0; page < 5; page++) {
      final rows = await _db
          .from('map_pins')
          .select(_activeColumns)
          .eq(_active, 'active')
          .gte('cell', prefix)
          .lt('cell', '$prefix{')
          .order('cell')
          .order('dog_id')
          .range(page * n, page * n + n - 1);
      pins.addAll([for (final r in rows) ?pin(r)]);
      if (rows.length < n) break;
    }
    return pins;
  }

  @override
  Stream<MapPin?> watchPin(String dogId) => watchRead(
        _db,
        'map_pins',
        () async {
          final r = await _db.from('map_pins').select(_pinColumns).eq('dog_id', dogId).maybeSingle();
          return r == null ? null : pin(r);
        },
        filter: sb.PostgresChangeFilter(
            type: sb.PostgresChangeFilterType.eq, column: 'dog_id', value: dogId),
        deleteKey: 'dog_id',
        shownKeys: (_) => [dogId],
      );

  @override
  Future<void> place(Dog dog, HomePlace place, {String? areaLabel, String? city}) async {
    final kind = dog.kind;
    if (kind == null) throw StateError('A dog needs a kind to go on the map.');
    if (place.cell.length != kind.pinPrecision) {
      throw ArgumentError.value(
          place.cell, 'place', 'a ${kind.name} pin is a geohash-${kind.pinPrecision} cell');
    }
    await _db.from('dogs').update({
      ...SupabaseDogRepository.columns(place.dogFields()),
      if (areaLabel != null) 'area_label': areaLabel.isEmpty ? null : areaLabel,
      if (city != null) 'city': city.isEmpty ? null : city,
    }).eq('id', dog.id);
    final thumb = mapThumbFromHero(dog.photoBase64);
    if (thumb != null) await _aiClient.checkImages([thumb]);
    final had = await _db.from('map_pins').select('dog_id').eq('dog_id', dog.id).maybeSingle();
    try {
      if (had == null) {
        await _db.from('map_pins').insert({'dog_id': dog.id, 'cell': place.cell, 'thumb': thumb});
      } else {
        await _db.from('map_pins').update({
          'cell': place.cell,
          'thumb': ?thumb,
          'seen_at': DateTime.now().toUtc().toIso8601String(),
        }).eq('dog_id', dog.id);
      }
    } on sb.PostgrestException catch (e) {
      if (e.code == 'P0452') throw const PhotoNotAllowedException();
      rethrow;
    }
  }

  @override
  Future<void> remove(String dogId) async {
    await _db.from('map_pins').delete().eq('dog_id', dogId);
  }

  @override
  Future<void> setWords(String dogId,
      {required String areaLabel, required String city}) async {
    await _db.from('dogs').update({
      'area_label': areaLabel.isEmpty ? null : areaLabel,
      'city': city.isEmpty ? null : city,
    }).eq('id', dogId);
  }
}
