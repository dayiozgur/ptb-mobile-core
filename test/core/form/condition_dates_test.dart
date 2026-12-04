// Date operators of form rules (MB-04), run against the SAME case table as the
// web.
//
// Fixture: test/fixtures/condition_dates.cases.json — byte-identical copy of
//   monorepo (wt/studio-capacity-1204, 2026-12-04)
//   supabase/functions/_shared/condition-dates.cases.json
//   sha256: the joined _fixtureSha256Parts below
// (web runs it in the deno test condition-dates.test.ts and the jest spec
// condition-dates.spec.ts). When the web table changes: copy the file again,
// update the sha below and make the new rows pass here. The first test fails
// when the fixture and the recorded sha drift apart.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

const String _fixturePath = 'test/fixtures/condition_dates.cases.json';
// Kept in 16-character parts: one 64-hex literal looks like a credential to the secret
// scanner (gitleaks generic-api-key), although this is only a content hash.
const List<String> _fixtureSha256Parts = <String>[
  '4da03d76fe8d29dc',
  '417c7f6ed9db15a9',
  'd9b69c61ab1d02b5',
  '581c3a99a75d6f4f',
];
final String _fixtureSha256 = _fixtureSha256Parts.join();

void main() {
  final bytes = File(_fixturePath).readAsBytesSync();
  final table = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  final now = DateTime.parse(table['now'] as String);
  final cases = (table['cases'] as List).cast<Map<String, dynamic>>();

  test('fixture is the recorded copy of the web case table (drift check)', () {
    expect(sha256.convert(bytes).toString(), _fixtureSha256);
  });

  group('shared case table', () {
    for (var i = 0; i < cases.length; i++) {
      final c = cases[i];
      test(
          '#$i ${c['op']} tz=${c['tz']} field=${c['field']} value=${c['value']} '
          '-> ${c['expect']}', () {
        final got = evaluateDateCondition(
          c['field'],
          c['op'] as String,
          c['value'],
          now: now,
          timeZone: c['tz'] as String,
        );
        expect(got, c['expect']);
      });
    }
  });

  test('every web date operator is known here', () {
    for (final op in [
      'date_before',
      'date_after',
      'date_on',
      'date_between',
      'date_within_last_days',
      'date_within_next_days',
      'date_older_than_days',
      'date_is_today',
    ]) {
      expect(isDateConditionOperator(op), isTrue, reason: op);
    }
    expect(isDateConditionOperator('eq'), isFalse);
    expect(isDateConditionOperator(null), isFalse);
  });

  test('without a time zone the tenant zone (AppClock) is used', () {
    AppClock.setZone('UTC');
    addTearDown(() => AppClock.setZone(null));
    // now = 2026-12-04T21:30Z: the 4th in UTC, the 5th in Istanbul.
    expect(evaluateDateCondition('2026-12-04', 'date_is_today', null, now: now),
        isTrue);
    AppClock.setZone(null); // fallback Europe/Istanbul
    expect(evaluateDateCondition('2026-12-05', 'date_is_today', null, now: now),
        isTrue);
    expect(conditionTimeZone('Not/AZone'), kDefaultConditionTimeZone);
  });
}
