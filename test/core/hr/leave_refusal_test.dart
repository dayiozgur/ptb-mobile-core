import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/widget_test_helpers.dart';

/// Answers of the leave triggers, new (20261225300001 / 300004) and old.
void main() {
  final before = Intl.defaultLocale;
  setUp(() => Intl.defaultLocale = 'tr_TR');
  tearDown(() async {
    Intl.defaultLocale = before;
    await sl.reset();
  });

  PostgrestException refused(String message,
          {String code = '23514', Object? details, String? hint}) =>
      PostgrestException(
          message: message, code: code, details: details, hint: hint);

  final tooFew = refused(
    'leave_requests: insufficient leave balance (2.5 remaining, 4 requested)',
    details: 'ERR_LEAVE_BALANCE',
    hint: '{"left":2.5,"asked":4,"type":"Yıllık izin","year":2027}',
  );

  test('the numbers of the refusal, for the person', () {
    final r = LeaveRefusal.of(tooFew, LeaveRefusalReader.own)!;
    expect(r.key, 'leave.refusal.balance.own');
    expect(
        r.text,
        'Days you have left for 2027: 2,5 (Yıllık izin). You asked for 4. '
        'Ask for fewer days or choose another leave type.');
  });

  test('the keyword of the language, filled with the numbers', () {
    registerFake<LocalizationService>(_Texts({
      'leave.refusal.balance.approver':
          '{{year}}: {{left}} kaldı, {{asked}} istendi ({{type}})',
    }));
    expect(LeaveRefusal.of(tooFew, LeaveRefusalReader.approver)!.text,
        '2027: 2,5 kaldı, 4 istendi (Yıllık izin)');
  });

  test('annual leave: when the next right begins', () {
    final r = LeaveRefusal.of(
        refused('x',
            details: 'ERR_LEAVE_BALANCE',
            hint: '{"left":0,"asked":3,"type":"Yıllık izin","year":2026,'
                '"right_date":"2026-12-31","right_days":14}'),
        LeaveRefusalReader.own)!;
    expect(r.text, endsWith('The next right begins on 31.12.2026: 14 days.'));
  });

  test('a next right of 0 days, or without a number, is not announced', () {
    for (final days in ['0', '-1', 'null', '"14"']) {
      final r = LeaveRefusal.of(
          refused('x',
              details: 'ERR_LEAVE_BALANCE',
              hint: '{"left":0,"asked":3,"type":"Yıllık izin","year":2026,'
                  '"right_date":"2026-12-31","right_days":$days}'),
          LeaveRefusalReader.own)!;
      expect(r.next, isNull, reason: days);
      expect(r.key, 'leave.refusal.balance.own');
    }
  });

  test('a server without the code: its sentence is recognised, never shown',
      () {
    const said =
        'leave_requests: insufficient leave balance (2 remaining, 4 requested)';
    for (final e in [
      refused(said, code: 'P0001'),
      // the code, but numbers nobody can read
      refused(said, details: 'ERR_LEAVE_BALANCE', hint: 'soon'),
      refused(said,
          details: 'ERR_LEAVE_BALANCE',
          hint: '{"left":"2","asked":4,"type":"Annual","year":2026}'),
      refused(said, details: 'ERR_LEAVE_BALANCE'),
    ]) {
      expect(LeaveRefusal.of(e, LeaveRefusalReader.own)!.text,
          'You do not have enough days left for this leave.');
      expect(LeaveRefusal.of(e, LeaveRefusalReader.approver)!.key,
          'leave.approvals.error_insufficient_balance');
    }
  });

  test('other refusals of the triggers have a text, too', () {
    String key(String message, LeaveRefusalReader reader) =>
        LeaveRefusal.of(refused(message, code: 'P0001'), reader)!.key;
    const overlap =
        'leave_requests: overlapping request exists for this staff';
    expect(key(overlap, LeaveRefusalReader.own), 'leave.request.overlap');
    expect(key(overlap, LeaveRefusalReader.approver),
        'leave.approvals.error_overlap');
    expect(key('leave_requests: self-approval is not allowed',
        LeaveRefusalReader.approver), 'leave.approvals.error_self_approval');
    expect(key('leave_requests: only the approver may decide',
        LeaveRefusalReader.approver), 'leave.approvals.error_not_approver');
  });

  test('anything else is not explained', () {
    expect(LeaveRefusal.of(refused('no'), LeaveRefusalReader.own), isNull);
    expect(LeaveRefusal.of(Exception('overlapping'), LeaveRefusalReader.own),
        isNull);
  });
}

class _Texts implements LocalizationService {
  _Texts(this.table);
  final Map<String, String> table;

  @override
  String translate(String key, {Map<String, dynamic>? params}) {
    var text = table[key] ?? key;
    params?.forEach((k, v) => text = text.replaceAll('{{$k}}', '$v'));
    return text;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
