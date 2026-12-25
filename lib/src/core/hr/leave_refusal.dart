import 'dart:convert';

import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../localization/translate_or.dart';

/// Who reads the refusal: the person who asked, or the approver.
enum LeaveRefusalReader { own, approver }

/// Why the server refused leave, as words for the reader (web
/// `leaveBalanceRefusalText` and `leaveErrorKey`).
///
/// Too few days: DETAIL `ERR_LEAVE_BALANCE`, HINT = the numbers as JSON. A
/// server without the code answers with a sentence in English for programmers
/// ("leave_requests: insufficient …"): recognised, never shown.
class LeaveRefusal {
  /// Keyword of the text, its English fallback and its `{{name}}` values.
  final String key;
  final String fallback;
  final Map<String, Object?> params;

  /// Second sentence: when the next right begins (annual leave), or null.
  final LeaveRefusal? next;

  const LeaveRefusal(this.key, this.fallback,
      {this.params = const {}, this.next});

  static const String balanceCode = 'ERR_LEAVE_BALANCE';

  String get text {
    final own = tOr(key, fallback, params: params);
    return next == null ? own : '$own ${next!.text}';
  }

  /// Null = no refusal this class knows: the caller keeps its general text.
  static LeaveRefusal? of(Object? error, LeaveRefusalReader reader) {
    if (error is! PostgrestException) return null;
    final own = reader == LeaveRefusalReader.own;
    if (error.details == balanceCode) {
      final numbers = _balance(error.hint, own);
      if (numbers != null) return numbers;
    }
    final said = error.message.toLowerCase();
    if (said.contains('overlapping')) {
      return own
          ? const LeaveRefusal('leave.request.overlap',
              'You already have a leave request in these days.')
          : const LeaveRefusal('leave.approvals.error_overlap',
              'Another leave of this person falls in these days.');
    }
    if (error.details == balanceCode || said.contains('insufficient')) {
      return own
          ? const LeaveRefusal('leave.request.insufficient_balance',
              'You do not have enough days left for this leave.')
          : const LeaveRefusal('leave.approvals.error_insufficient_balance',
              'The employee does not have enough days left.');
    }
    if (said.contains('self-approval')) {
      return const LeaveRefusal('leave.approvals.error_self_approval',
          'You cannot decide on your own request.');
    }
    if (said.contains('only the approver') ||
        said.contains('only an approver') ||
        said.contains('may decide')) {
      return const LeaveRefusal('leave.approvals.error_not_approver',
          'Only the approver of this request can decide.');
    }
    return null;
  }

  static LeaveRefusal? _balance(String? hint, bool own) {
    Object? h;
    try {
      h = jsonDecode(hint ?? '');
    } on FormatException {
      return null;
    }
    if (h is! Map) return null;
    final left = h['left'], asked = h['asked'], type = h['type'];
    final year = h['year'];
    if (left is! num || asked is! num || type is! String || year is! num) {
      return null;
    }
    return LeaveRefusal(
      own ? 'leave.refusal.balance.own' : 'leave.refusal.balance.approver',
      own
          ? 'Days you have left for {{year}}: {{left}} ({{type}}). You asked '
              'for {{asked}}. Ask for fewer days or choose another leave type.'
          : 'Not approved. Days the employee has left for {{year}}: {{left}} '
              '({{type}}). Requested: {{asked}}. Reject the request or ask HR '
              'to correct the balance.',
      params: {
        'left': _number(left),
        'asked': _number(asked),
        'type': type,
        // A year is no quantity: 2027, never 2.027.
        'year': '${year.toInt()}',
      },
      next: _next(h['right_date'], h['right_days']),
    );
  }

  static LeaveRefusal? _next(Object? date, Object? days) {
    final day = date is String ? DateTime.tryParse(date) : null;
    if (day == null || days is! num || days <= 0) return null;
    return LeaveRefusal(
      'leave.right.refusal_date',
      'The next right begins on {{date}}: {{days}} days.',
      params: {
        'date': '${_two(day.day)}.${_two(day.month)}.${day.year}',
        'days': _number(days),
      },
    );
  }

  static String _two(int v) => '$v'.padLeft(2, '0');

  static String _number(num v) => NumberFormat.decimalPattern().format(v);
}
