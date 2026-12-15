import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../localization/localization_service.dart';
import 'entitlement_errors.dart';
import 'exceptions.dart';

/// Which kind of refusal the server gave (see [AccessErrors.refusalOf]).
///
/// All three are "calm" states: the UI shows a translated one-liner and never
/// retries, but the text differs — "you may not do this" vs. "this record is
/// locked in its status" vs. "a field you changed is not yours to change".
enum AccessRefusal {
  /// Not a refusal (a network error, a validation error, a 401 …).
  none,

  /// Not allowed (`42501`, RLS, 403 …).
  denied,

  /// The record sits in a locked status and the caller may not unlock it:
  /// Postgres `42501` with message prefix `record_locked:`, or the
  /// `form-submit` Edge Function's `409 ERR_RECORD_LOCKED`.
  recordLocked,

  /// The caller wrote a field that is hidden / read-only for them: Postgres
  /// `42501` with message prefix `field_write_forbidden:`, or `form-submit`'s
  /// `403 ERR_FIELD_FORBIDDEN`.
  fieldForbidden,
}

/// **"You are not allowed" is not an error.**
///
/// The server narrows what a role may read or write (row-level security,
/// column grants, tenant-admin-only RPCs — e.g. managers no longer have
/// tenant-wide access to staff documents, KVKK consents, performance reviews,
/// goals or the leave ledger; salary / IBAN / national-id writes are
/// tenant-admin only). When such a rule refuses a call the app must show a
/// calm, translated "no access" state — never a red "could not load — retry"
/// loop and never the raw exception text.
///
/// Reads that RLS simply filters return an EMPTY result (no exception): that is
/// the normal empty-by-design state and needs nothing from here.
class AccessErrors {
  AccessErrors._();

  /// Keyword keys.
  static const String titleKey = 'common.no_access.title';
  static const String messageKey = 'common.no_access.message';

  /// One-line text for a refused ACTION (already in the keywords table).
  static const String actionKey = 'error.no_permission';

  /// One-line text for a write refused because the record is locked in its
  /// status (`record_locked:` / `ERR_RECORD_LOCKED`).
  static const String lockedKey = 'error.record_locked';
  static const String lockedFallback =
      'This record is locked in its current status and cannot be changed';

  /// One-line text for a write refused because it touched a field the person
  /// may not change (`field_write_forbidden:` / `ERR_FIELD_FORBIDDEN`).
  static const String fieldForbiddenKey = 'error.field_forbidden';
  static const String fieldForbiddenFallback =
      'You do not have permission to change one of the fields';

  static final RegExp _deniedText = RegExp(
    r'permission denied|row-level security|insufficient[_ ]privilege|not authori[sz]ed|forbidden|access denied',
    caseSensitive: false,
  );

  /// Did the server refuse the call because the caller is not allowed?
  ///
  ///  * PostgREST / Postgres `42501` (insufficient_privilege: RLS violation on
  ///    a write, revoked table / column grant, an RPC that raises it);
  ///  * HTTP 403 from PostgREST or an Edge Function;
  ///  * the app's own [AuthorizationException].
  ///
  /// A 401 (expired session) is NOT "no access" — that is a sign-in problem.
  ///
  /// A locked record and a forbidden field are refusals too (see
  /// [refusalOf]); both are `true` here so every existing "denied" branch
  /// (no retry, calm text, queue drop) covers them.
  static bool isDenied(Object? error) =>
      refusalOf(error) != AccessRefusal.none;

  static final RegExp _lockedText =
      RegExp(r'(^|[^a-z_])record_locked:', caseSensitive: false);
  static final RegExp _fieldText =
      RegExp(r'(^|[^a-z_])field_write_forbidden:', caseSensitive: false);

  /// Classifies the refusal of a lock / field-permission rule (server
  /// 2026-12-04). Plain `42501` / 403 without these markers is
  /// [AccessRefusal.denied]; anything that is not a refusal is
  /// [AccessRefusal.none].
  ///
  ///  * direct `form_submissions` / `form_field_values` writes: Postgres
  ///    `42501`, message `record_locked: …` or `field_write_forbidden: a, b`;
  ///  * `form-submit` Edge Function: `409 ERR_RECORD_LOCKED`,
  ///    `403 ERR_FIELD_FORBIDDEN` (body `{success:false, error:{code,message}}`).
  static AccessRefusal refusalOf(Object? error) {
    if (error == null) return AccessRefusal.none;
    if (error is PostgrestException) {
      final text = '${error.message} ${error.details ?? ''}';
      if (error.code == '42501' || error.code == '403') {
        if (_lockedText.hasMatch(text)) return AccessRefusal.recordLocked;
        if (_fieldText.hasMatch(text)) return AccessRefusal.fieldForbidden;
        return AccessRefusal.denied;
      }
      return _deniedText.hasMatch(error.message)
          ? AccessRefusal.denied
          : AccessRefusal.none;
    }
    if (error is FunctionException) {
      final code = functionErrorCode(error);
      if (code == 'ERR_RECORD_LOCKED') return AccessRefusal.recordLocked;
      if (code == 'ERR_FIELD_FORBIDDEN') return AccessRefusal.fieldForbidden;
      final text = _functionText(error);
      if (_lockedText.hasMatch(text)) return AccessRefusal.recordLocked;
      if (_fieldText.hasMatch(text)) return AccessRefusal.fieldForbidden;
      if (error.status == 403 || code == 'ERR_FORBIDDEN' || code == '42501') {
        return AccessRefusal.denied;
      }
      return AccessRefusal.none;
    }
    if (error is AuthorizationException) return AccessRefusal.denied;
    return AccessRefusal.none;
  }

  /// The server's own error code of a failed Edge Function call
  /// (`{success:false, error:{code}}`, or a flat `code`), else null.
  static String? functionErrorCode(FunctionException e) {
    final d = e.details;
    if (d is! Map) return null;
    final err = d['error'];
    if (err is Map && err['code'] != null) return err['code'].toString();
    final code = d['code'];
    return code is String ? code : null;
  }

  static String _functionText(FunctionException e) {
    final d = e.details;
    if (d is String) return d;
    if (d is Map) {
      final err = d['error'];
      if (err is Map && err['message'] is String) return err['message'] as String;
      if (err is String) return err;
      if (d['message'] is String) return d['message'] as String;
    }
    return '';
  }

  /// Field codes a [AccessRefusal.fieldForbidden] refusal names (empty when
  /// none are named). For the form to mark them (MB-03); never shown raw.
  static List<String> forbiddenFields(Object? error) {
    String text;
    if (error is PostgrestException) {
      text = error.message;
    } else if (error is FunctionException) {
      final d = error.details;
      final fromBody = d is Map
          ? (d['fields'] ?? (d['error'] is Map ? (d['error'] as Map)['fields'] : null))
          : null;
      if (fromBody is List) {
        return fromBody.whereType<String>().toList();
      }
      text = _functionText(error);
    } else {
      return const [];
    }
    final m = _fieldText.firstMatch(text);
    if (m == null) return const [];
    return text
        .substring(m.end)
        .split(',')
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty)
        .toList();
  }

  static String _t(String key, String fallback) {
    if (!sl.isRegistered<LocalizationService>()) return fallback;
    final v = sl<LocalizationService>().translate(key);
    return v == key ? fallback : v;
  }

  /// User-facing one-liner for a FAILED ACTION: the translated "no permission"
  /// text when the server refused it, else the caller's own [fallback] text.
  /// Never the raw exception (it carries SQL / policy names).
  static String actionMessage(Object? error, {required String fallback}) {
    // A write refused because the subscription lapsed (read-only / locked) is not a generic failure.
    final lapse = isEntitlementError(error);
    if (lapse != null) return lapseActionText(lapse);
    switch (refusalOf(error)) {
      case AccessRefusal.none:
        return fallback;
      case AccessRefusal.recordLocked:
        return lockedActionText();
      case AccessRefusal.fieldForbidden:
        return fieldForbiddenActionText();
      case AccessRefusal.denied:
        return deniedActionText();
    }
  }

  /// "The subscription ended, so the change was not saved" one-liner for the read-only / locked states.
  static String lapseActionText(LicenseAccessState state) =>
      state == LicenseAccessState.locked
          ? _t('mobile.license.write_refused_locked',
              'This workspace is locked because its subscription has ended, so the change was not saved.')
          : _t('mobile.license.write_refused_read_only',
              'This workspace is read-only because its subscription has ended, so the change was not saved.');

  /// "This record is locked" one-liner.
  static String lockedActionText() => _t(lockedKey, lockedFallback);

  /// "You may not change one of the fields" one-liner.
  static String fieldForbiddenActionText() =>
      _t(fieldForbiddenKey, fieldForbiddenFallback);

  /// The translated "you may not do this" one-liner — also for an action the
  /// app refuses before calling the server (a permission snapshot says no).
  static String deniedActionText() =>
      _t(actionKey, 'You do not have permission to perform this action');
}
