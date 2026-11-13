import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../errors/access_errors.dart';
import '../localization/localization_service.dart';

/// Server refusals of PDKS (attendance) writes.
///
/// Since 2026-11-13 a month locked for payroll (`attendance_locks`) is
/// immutable: the `attendance_records` trigger raises SQLSTATE `55000`
/// `period_locked`, and `fn_pdks_geo_punch` answers
/// `{"ok": false, "error": "period_locked"}` instead of writing.
class PdksErrors {
  PdksErrors._();

  /// Keyword key of the "month locked for payroll" message.
  static const String periodLockedKey = 'hr.pdks.period_locked';

  /// Keyword key of "this write changed nothing" (0 rows affected).
  static const String notChangedKey = 'hr.pdks.not_changed';

  /// `55000` from the lock trigger / `fn_pdks_correct_punch` (or the
  /// `period_locked` text in any error the app re-throws).
  static bool isPeriodLocked(Object? error) {
    if (error == null) return false;
    if (error is PostgrestException) {
      return error.code == '55000' || error.message.contains('period_locked');
    }
    return error.toString().contains('period_locked');
  }

  /// The RPC is not deployed yet (PostgREST `PGRST202`, Postgres `42883`).
  static bool isMissingFunction(Object? error) =>
      error is PostgrestException &&
      (error.code == 'PGRST202' || error.code == '42883');

  /// A refusal that will never succeed on retry: locked month or not allowed.
  static bool isPermanentRefusal(Object? error) =>
      isPeriodLocked(error) || AccessErrors.isDenied(error);

  static String _t(String key, String fallback) {
    if (!sl.isRegistered<LocalizationService>()) return fallback;
    final v = sl<LocalizationService>().translate(key);
    return v == key ? fallback : v;
  }

  /// Translated "month locked" text (built-in tr / en / de fallbacks in
  /// `app_localizations.dart`; English here only when no locale service).
  static String periodLockedText() => _t(periodLockedKey,
      'This month is locked for payroll. Attendance can no longer be changed.');

  /// Translated "nothing was changed" text.
  static String notChangedText() =>
      _t(notChangedKey, 'Nothing was changed. Refresh and try again.');
}

/// Result of an attendance write that must not throw into the UI.
enum PdksWriteOutcome {
  ok,

  /// The month is locked for payroll (`55000` / `period_locked`).
  periodLocked,

  /// The caller may not do this (`42501`, RLS, 403).
  denied,

  /// The write affected no row (RLS filtered it, or the row is gone).
  notChanged,

  /// Nothing to reopen / close.
  nothingToDo,

  /// A required reason is missing or outside the accepted length.
  reasonRequired,

  failed;

  bool get isOk => this == PdksWriteOutcome.ok;

  static PdksWriteOutcome fromError(Object error) {
    if (PdksErrors.isPeriodLocked(error)) return PdksWriteOutcome.periodLocked;
    if (AccessErrors.isDenied(error)) return PdksWriteOutcome.denied;
    return PdksWriteOutcome.failed;
  }
}
