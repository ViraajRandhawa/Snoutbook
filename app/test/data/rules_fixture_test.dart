import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/env/app_version.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/scan/scan_result.dart';

/// The writes a pick and its review really make, as JSON. tools/rules_suite.js
/// sends exactly these to the rules, so the rules and the app can't drift apart
/// while each has its own passing tests.
///
/// When a payload changes on purpose: run this with UPDATE_FIXTURES=1 (or copy
/// the JSON it prints) and let the rules suite judge the new file.
const _path = '../tools/fixtures/app_writes.json';

const _time = {r'$': 'serverTimestamp'};
const _delete = {r'$': 'delete'};
const _pipelineVersion = 'pv-test';
const _top3 = [
  {'label': 'indie', 'confidence': 0.8},
];

final _crop = Uint8List.fromList(List.generate(64, (i) => i));

Dog _dog(String id) => Dog(
      id: id,
      name: id,
      status: 'active',
      sex: 'male',
      ageBand: 'adult',
      earNotch: 'yes',
      collar: 'unsure',
      temperamentTags: const [],
      registeredBy: 'alice',
    );

/// The ids the rules suite seeds: both registered by alice.
final _seen = _dog('dog-alice');
final _near = _dog('dog-ai');

ConfirmationTicket _ticket(String scanId) => ConfirmationTicket(
      scanId: scanId,
      crop: _crop,
      breedTop3: _top3,
      pipelineVersion: _pipelineVersion,
    );

/// What the service answered; the suite's receipt holds the same numbers.
PickRound _round(String scanId, {bool scored = true}) => PickRound(
      offer: PickOffer(
        area: {
          'dog-alice': (
            score: scored ? 0.88 : null,
            breedAgreement: scored ? 0.5 : null,
          ),
          'dog-ai': (
            score: scored ? 0.41 : null,
            breedAgreement: scored ? 0.2 : null,
          ),
        },
        candidates: [
          if (scored)
            ScanCandidate(
                dog: _seen, score: 0.91, rank: 1, breedAgreement: 0.5),
        ],
        modelId: 'm-test',
        topDogId: scored ? 'dog-alice' : null,
        topScore: scored ? 0.91 : null,
        ticket: _ticket(scanId),
      ),
      options: [_seen, _near],
    );

Map<String, Object?> _pick(
  String scanId,
  Dog? dog, {
  String uid = 'dave',
  bool trainingOk = false,
  bool scored = true,
}) =>
    pickCreate(
      uid: uid,
      dog: dog,
      round: _round(scanId, scored: scored),
      ticket: _ticket(scanId),
      trainingOk: trainingOk,
      createdAt: _time,
    );

/// How the app reads back the pick it made, for the review.
Map<String, Object?> _review({required bool teach, required bool approve}) =>
    reviewUpdate(
      item: ScanConfirmation(
        id: 'x',
        dogId: 'dog-alice',
        status: ConfirmationStatus.pending,
        isPick: true,
        trainingOk: teach,
      ),
      uid: 'root',
      approve: approve,
      reviewedAt: _time,
      deleted: _delete,
    );

Object? _json(Object? value) => switch (value) {
      Blob(:final bytes) => {r'$': 'bytes', 'base64': base64Encode(bytes)},
      Map() => {
          for (final e in value.entries)
            // The version moves with every release and the rules only check
            // that it is a short string.
            '${e.key}': e.key == 'appVersion' && e.value == kAppVersion
                ? '1.0.0'
                : _json(e.value),
        },
      List() => [for (final v in value) _json(v)],
      _ => value,
    };

void main() {
  test('the app writes what the rules suite tests', () {
    // `day` is the suite's own today; 1 stands for it.
    final first = quotaUpdate(old: null, today: 1, scanId: 'f-seen');
    final second = quotaUpdate(old: first, today: 1, scanId: 'f-teach');
    final third = quotaUpdate(old: second, today: 1, scanId: 'f-area');
    final fourth = quotaUpdate(old: third, today: 1, scanId: 'f-bare');
    final writes = _json({
      'crop': Blob(_crop),
      'creates': {
        'f-seen': {'data': _pick('f-seen', _seen), 'quota': first},
        'f-teach': {
          'data': _pick('f-teach', _seen, trainingOk: true),
          'quota': second,
        },
        'f-area': {'data': _pick('f-area', _near), 'quota': third},
        'f-bare': {
          'data': _pick('f-bare', _near, scored: false),
          'quota': fourth,
        },
        'f-owner': {
          'data': _pick('f-owner', _seen, uid: 'alice', trainingOk: true),
          'quota': quotaUpdate(old: null, today: 1, scanId: 'f-owner'),
        },
        // Teaching on changes nothing about a "none".
        'f-none': {'data': _pick('f-none', null, trainingOk: true)},
        'f-nonebare': {'data': _pick('f-nonebare', null, scored: false)},
      },
      'reviews': {
        'f-seen': _review(teach: false, approve: true),
        'f-teach': _review(teach: true, approve: true),
        'f-area': _review(teach: false, approve: false),
        'f-owner': _review(teach: true, approve: false),
      },
    });
    final text = '${const JsonEncoder.withIndent('  ').convert(writes)}\n';
    final file = File(_path);
    if (Platform.environment['UPDATE_FIXTURES'] == '1') {
      file.writeAsStringSync(text);
    }
    expect(
      jsonDecode(file.readAsStringSync()),
      jsonDecode(text),
      reason: 'a payload changed. If that is meant, $_path must be:\n$text',
    );
  });
}
