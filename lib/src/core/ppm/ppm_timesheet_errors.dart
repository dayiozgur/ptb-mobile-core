import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../localization/localization_service.dart';

/// Server refusal of logging work in a submitted/approved timesheet week.
///
/// `fn_ppm_log_work` raises `ppm_timesheet_locked` with SQLSTATE `P0TS1` and
/// DETAIL `week_start=YYYY-MM-DD` (2026-12-14). The keyword key is shared with
/// the web (`ppm.timesheet.locked`).
class PpmTimesheetErrors {
  PpmTimesheetErrors._();

  static const String lockedKey = 'ppm.timesheet.locked';
  static const String lockedFallback =
      'This timesheet week is submitted or approved. Work can no longer be logged in it.';
  static const String lockedSqlState = 'P0TS1';

  static bool isLocked(Object? error) {
    if (error == null) return false;
    if (error is PostgrestException) {
      return error.code == lockedSqlState ||
          error.message.contains('ppm_timesheet_locked');
    }
    return error.toString().contains('ppm_timesheet_locked');
  }

  /// `week_start` value out of the error DETAIL (`week_start=2026-12-07`), or null.
  static String? weekStart(Object? error) {
    final text = error is PostgrestException
        ? '${error.details ?? ''} ${error.message}'
        : error.toString();
    final m = RegExp(r'week_start=(\d{4}-\d{2}-\d{2})').firstMatch(text);
    return m?.group(1);
  }

  /// Translated message; [fallback] text when no locale service / no keyword.
  static String lockedText() {
    if (!sl.isRegistered<LocalizationService>()) return lockedFallback;
    final v = sl<LocalizationService>().translate(lockedKey);
    return v == lockedKey ? lockedFallback : v;
  }
}
