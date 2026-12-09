import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;

/// A stored time from either backend (ADR-0049): a Firestore [Timestamp], or
/// the ISO 8601 string PostgREST sends for a timestamptz.
DateTime? dateOf(Object? v) => switch (v) {
      final Timestamp t => t.toDate(),
      final DateTime d => d,
      final String s => DateTime.tryParse(s)?.toLocal(),
      _ => null,
    };
