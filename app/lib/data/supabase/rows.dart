import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// `snake_case` column names to the `camelCase` keys the Firestore-era model
/// mappers read, so one `fromMap` serves both backends. Nested maps are left
/// alone: jsonb columns already hold camelCase keys.
Map<String, dynamic> camelKeys(Map<String, dynamic> row) => {
      for (final e in row.entries) _camel(e.key): e.value,
    };

String _camel(String k) {
  final parts = k.split('_');
  return parts.first +
      parts.skip(1).map((p) => p.isEmpty ? p : p[0].toUpperCase() + p.substring(1)).join();
}

/// A timestamptz as PostgREST sends it (ISO 8601), or null.
DateTime? time(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// A stream that re-reads [read] on start and whenever Realtime reports a
/// change to [table] matching [filter]. Realtime only says "something
/// changed"; the re-read goes through RLS like any other select.
///
/// It also re-reads each time the channel joins: on the first join, for
/// changes made between the first read and the join; after a drop (the app
/// was in the background, the network changed), for changes made meanwhile,
/// which were never sent (M21). The first read doesn't wait for the join, so
/// a page shows at once even when Realtime can't connect.
///
/// Realtime sends no DELETE through a filtered channel, and on an RLS table
/// a DELETE carries only the primary key. So a filtered watch given a
/// [deleteKey] (the primary key) also listens to every DELETE on [table] and
/// re-reads when the deleted key is one [shownKeys] says is on screen, or
/// while a read is still on its way (A2). Realtime applies no RLS to those
/// DELETEs: every subscriber hears every deleted key, so only tables whose
/// keys are not private pass one: not `blocks` (its key says who blocked
/// whom) and not `scores` (its key is the account's id, so every deleted
/// account would be announced). Deletes arriving together (an account's
/// rows) re-read once.
Stream<T> watchRead<T>(
  sb.SupabaseClient db,
  String table,
  Future<T> Function() read, {
  sb.PostgresChangeFilter? filter,
  String? deleteKey,
  Iterable<Object?> Function(T value)? shownKeys,
}) {
  late final sb.RealtimeChannel channel;
  final name = 'w:$table:${filter?.column ?? ''}:${filter?.value ?? ''}:${DateTime.now().microsecondsSinceEpoch}';
  return Stream<T>.multi((out) {
    var closed = false;
    // Reads can overlap (a join and a change event at once) and answer out
    // of order: only the newest one started may land.
    var started = 0;
    var landed = 0;
    // The read the last delete started: one on its way for that reason
    // doesn't make the next, unrelated DELETE a hit.
    var deleteRead = 0;
    Set<Object?>? shown;
    Timer? later;
    Future<void> emit() async {
      final mine = ++started;
      try {
        final v = await read();
        if (!closed && mine == started) {
          if (shownKeys != null) shown = shownKeys(v).toSet();
          out.add(v);
        }
      } catch (e, s) {
        if (!closed && mine == started) out.addError(e, s);
      } finally {
        if (mine > landed) landed = mine;
      }
    }

    var bound = db.channel(name).onPostgresChanges(
          event: sb.PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          filter: filter,
          callback: (_) => emit(),
        );
    if (filter != null && deleteKey != null) {
      bound = bound.onPostgresChanges(
        event: sb.PostgresChangeEvent.delete,
        schema: 'public',
        table: table,
        callback: (p) {
          if (closed) return;
          // A read on its way may hold the row: the DELETE can't be ruled out.
          final reading = landed < started && started != deleteRead;
          if (!reading && !deleteHits(p.oldRecord, deleteKey, shown)) return;
          // One re-read per burst; it comes after every delete in the burst.
          if (later?.isActive ?? false) return;
          later = Timer(const Duration(milliseconds: 300), () {
            deleteRead = started + 1;
            unawaited(emit());
          });
        },
      );
    }
    channel = bound.subscribe((status, _) {
      if (status == sb.RealtimeSubscribeStatus.subscribed) unawaited(emit());
    });
    unawaited(emit());
    out.onCancel = () async {
      closed = true;
      later?.cancel();
      await db.removeChannel(channel);
    };
  });
}

/// Whether a DELETE whose old record is [old] touches what a watch shows:
/// its [key] column is among [shown]; yes when either is unknown.
bool deleteHits(Map<String, dynamic> old, String? key, Set<Object?>? shown) {
  if (key == null || shown == null) return true;
  return shown.contains(old[key]);
}
