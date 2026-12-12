import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../core/env/app_version.dart';
import '../confirmations/scan_confirmation.dart';
import '../dogs/dog.dart';
import '../scan/scan_result.dart';
import 'rows.dart';

/// Scan answers on Supabase (ADR-0049). A pick is one `submit_pick` call:
/// the server checks the receipt, the crop and the daily quota in one
/// transaction and writes the score and the top dog from the receipt.
class SupabaseConfirmationRepository implements ConfirmationRepository {
  SupabaseConfirmationRepository(this._db) : _admin = AdminCheck(supabaseClaims(_db));
  final sb.SupabaseClient _db;
  final AdminCheck _admin;

  static const _table = 'scan_confirmations';
  static const _columns =
      'scan_id, dog_id, confirmer_uid, answer, status, crop, scan, pick, training_ok, created_at';

  /// A row in the Firestore document's shape, crop as bytes, absent columns
  /// left out (so `pick` is there only on a pick).
  static Map<String, dynamic> docOf(Map<String, dynamic> row) {
    final m = camelKeys(row)..removeWhere((_, v) => v == null);
    final crop = m['crop'];
    if (crop is String) {
      final bytes = bytea(crop);
      if (bytes == null) {
        m.remove('crop');
      } else {
        m['crop'] = bytes;
      }
    }
    return m;
  }

  static ScanConfirmation confirmation(Map<String, dynamic> row) =>
      ScanConfirmation.fromMap(row['scan_id'] as String, docOf(row));

  /// PostgREST sends bytea as `\x` and hex.
  static Uint8List? bytea(String s) {
    if (!s.startsWith(r'\x') || s.length.isOdd) return null;
    final out = Uint8List((s.length - 2) ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final b = int.tryParse(s.substring(2 + 2 * i, 4 + 2 * i), radix: 16);
      if (b == null) return null;
      out[i] = b;
    }
    return out;
  }

  static String hex(Uint8List bytes) =>
      r'\x' + bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// The legacy yes/no answer is not carried over (ADR-0049): with AI matching
  /// off only picks are written.
  @override
  Future<void> answer({
    required String uid,
    required Dog dog,
    required bool yes,
    required ConfirmationTicket ticket,
    required int rank,
    required double score,
    double? breedAgreement,
  }) async {
    debugPrint('answer(): not on the Supabase backend; scan ${ticket.scanId} ignored');
  }

  @override
  Future<void> pick({
    required String uid,
    required Dog? dog,
    required PickRound round,
    required ConfirmationTicket ticket,
    bool trainingOk = false,
  }) async {
    final top = round.offer.topScore == null ? null : round.offer.topDogId;
    try {
      await _db.rpc<String>('submit_pick', params: {
        'p_scan': ticket.scanId,
        'p_dog': dog?.id,
        'p_pick': {
          'shown_count': round.options.length,
          if (dog != null) ...{
            'picked_index': round.options.indexWhere((d) => d.id == dog.id),
            'top_shown': top != null && round.options.any((d) => d.id == top),
          },
          'app_version': kAppVersion,
        },
        'p_crop': dog == null ? null : hex(ticket.crop),
        'p_training_ok': dog == null ? null : (trainingOk ? true : null),
      });
    } on sb.PostgrestException catch (e) {
      final quota = e.code == 'P0429';
      if (e.code != '23505' && !quota) rethrow;
      // Sent twice (a retry after a lost answer) is fine if it is the same.
      final stored = await _db.from(_table).select(_columns).eq('scan_id', ticket.scanId).maybeSingle();
      if (stored == null) {
        if (quota) throw const QuotaUsedUp();
        rethrow;
      }
      final doc = docOf(stored);
      final taught = parseTrainingOk(doc);
      if (doc['answer'] != (dog == null ? 'none' : 'yes') || doc['dogId'] != dog?.id || taught != trainingOk) {
        throw AlreadyPicked(dogId: doc['dogId'] as String?, trainingOk: taught);
      }
    }
  }

  @override
  Future<void> linkNewDog({required String scanId, required String dogId}) =>
      _db.rpc<void>('set_new_dog', params: {'p_scan': scanId, 'p_dog': dogId});

  @override
  Future<List<PickRecord>> myPicks(String uid) async {
    final rows = await _db
        .from(_table)
        .select('dog_id, pick, created_at')
        .eq('confirmer_uid', uid)
        .order('created_at', ascending: false)
        .limit(kTallyPicks);
    return [for (final r in rows) ?PickRecord.fromMap(docOf(r))];
  }

  @override
  Stream<List<ScanConfirmation>> watchToReview() => watchRead(
        _db,
        _table,
        () async => (await _db
                .from(_table)
                .select(_columns)
                .eq('status', 'pending')
                .order('created_at', ascending: false))
            .map(confirmation)
            .toList(),
      );

  @override
  Stream<List<ScanConfirmation>> watchLearned({required String dogId, required String uid}) => watchRead(
        _db,
        _table,
        () async => (await _db
                .from(_table)
                .select(_columns)
                .eq('dog_id', dogId)
                .eq('confirmer_uid', uid)
                .eq('answer', 'yes')
                .eq('status', 'approved'))
            .map(confirmation)
            .where((c) => c.mayTeach || c.crop != null)
            .toList(),
        filter: sb.PostgresChangeFilter(
            type: sb.PostgresChangeFilterType.eq, column: 'dog_id', value: dogId),
        deleteKey: 'scan_id',
        shownKeys: (items) => items.map((c) => c.id),
      );

  @override
  Future<void> review({required ScanConfirmation item, required String uid, required bool approve}) =>
      _db.rpc<void>('review_confirmation', params: {'p_scan': item.id, 'p_approve': approve});

  @override
  Future<void> remove(String id) async {
    await _db.from(_table).delete().eq('scan_id', id);
  }

  @override
  Future<bool> isAdmin() => _admin();
}

/// Admin is `app_metadata.admin` on the Supabase user (ADR-0049).
ClaimsReader supabaseClaims(sb.SupabaseClient db) => ({required bool refresh}) async {
      if (refresh && db.auth.currentSession != null) {
        try {
          await db.auth.refreshSession();
        } on sb.AuthException {
          return null;
        }
      }
      return db.auth.currentUser?.appMetadata;
    };
