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
/// a page shows at once even when Realtime can't connect. Realtime
/// sends no DELETE through a filtered channel, so a screen that deletes
/// re-reads itself.
Stream<T> watchRead<T>(
  sb.SupabaseClient db,
  String table,
  Future<T> Function() read, {
  sb.PostgresChangeFilter? filter,
}) {
  late final sb.RealtimeChannel channel;
  final name = 'w:$table:${filter?.column ?? ''}:${filter?.value ?? ''}:${DateTime.now().microsecondsSinceEpoch}';
  return Stream<T>.multi((out) {
    var closed = false;
    // Reads can overlap (a join and a change event at once) and answer out
    // of order: only the newest one started may land.
    var started = 0;
    Future<void> emit() async {
      final mine = ++started;
      try {
        final v = await read();
        if (!closed && mine == started) out.add(v);
      } catch (e, s) {
        if (!closed && mine == started) out.addError(e, s);
      }
    }

    channel = db
        .channel(name)
        .onPostgresChanges(
          event: sb.PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          filter: filter,
          callback: (_) => emit(),
        )
        .subscribe((status, _) {
      if (status == sb.RealtimeSubscribeStatus.subscribed) unawaited(emit());
    });
    unawaited(emit());
    out.onCancel = () async {
      closed = true;
      await db.removeChannel(channel);
    };
  });
}
