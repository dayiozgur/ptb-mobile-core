import 'package:timezone/timezone.dart' as tz;

import '../time/app_clock.dart';

/// Date operators of form rules (2026-12-04) — the Dart twin of the web's
/// shared module `condition-dates.ts` (monorepo
/// `supabase/functions/_shared/condition-dates.ts`; same semantics, same case
/// table: `test/fixtures/condition_dates.cases.json`, see the header comment of
/// that file for the source path and sha256).
///
/// Every comparison is by CALENDAR DAY in one time zone: the tenant's
/// (`tenants.time_zone`, held by [AppClock.zoneName] once the tenant is
/// resolved) when known and valid, else [kDefaultConditionTimeZone]
/// (`Europe/Istanbul`, also the server's fallback). A date field
/// (`YYYY-MM-DD`) is that day; a date-time with an offset (`…Z`, `…+03:00`) is
/// the day it falls on in the zone; a date-time without one is a wall-clock
/// time there (its date part). A missing or unreadable field value never
/// matches.
const String kDefaultConditionTimeZone = 'Europe/Istanbul';

/// The date operators. Values: `date_before` / `date_after` / `date_on` a day
/// (`YYYY-MM-DD`, a date-time, or `today`); `date_between` two days (`[a, b]` or
/// `"a,b"`, inclusive, either order); `date_within_last_days` /
/// `date_within_next_days` / `date_older_than_days` a whole number of days
/// 0-3650; `date_is_today` none.
const List<String> kDateConditionOperators = [
  'date_before',
  'date_after',
  'date_on',
  'date_between',
  'date_within_last_days',
  'date_within_next_days',
  'date_older_than_days',
  'date_is_today',
];

/// Largest number of days a relative operator accepts (ten years).
const int kDateConditionMaxDays = 3650;

const int _dayMs = 86400000;
final RegExp _dateOnlyRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
final RegExp _dateTimeRe = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}(:?\d{2})?)?$');

/// True for one of [kDateConditionOperators].
bool isDateConditionOperator(Object? operator) =>
    operator is String && kDateConditionOperators.contains(operator);

/// A usable IANA zone name: [raw] when the tz database knows it, else
/// [kDefaultConditionTimeZone].
String conditionTimeZone(Object? raw) {
  if (raw is! String) return kDefaultConditionTimeZone;
  final name = raw.trim();
  if (name.isEmpty || name.length > 64) return kDefaultConditionTimeZone;
  return _location(name) == null ? kDefaultConditionTimeZone : name;
}

tz.Location? _location(String name) {
  AppClock.ensureInit();
  try {
    return tz.getLocation(name);
  } catch (_) {
    return null;
  }
}

/// Day number (days since 1970-01-01) of a valid calendar date, or null.
int? _dayNumber(int y, int m, int d) {
  final t = DateTime.utc(y, m, d);
  if (t.year != y || t.month != m || t.day != d) return null;
  return t.millisecondsSinceEpoch ~/ _dayMs;
}

int? _dayOfInstant(int epochMs, tz.Location loc) {
  final t = tz.TZDateTime.fromMillisecondsSinceEpoch(loc, epochMs);
  return _dayNumber(t.year, t.month, t.day);
}

/// The calendar day of [value] in the zone as a day number; null when the value
/// is not a date. [value] is a date / date-time string (or a [DateTime], read as
/// its instant); `today` is [now]'s day.
int? conditionDay(Object? value, String timeZone, DateTime now) {
  final loc = _location(conditionTimeZone(timeZone))!;
  return _conditionDay(value, loc, now);
}

int? _conditionDay(Object? value, tz.Location loc, DateTime now) {
  if (value is DateTime) {
    return _dayOfInstant(value.millisecondsSinceEpoch, loc);
  }
  if (value is! String) return null;
  final s = value.trim();
  if (s.toLowerCase() == 'today') {
    return _dayOfInstant(now.millisecondsSinceEpoch, loc);
  }
  final d = _dateOnlyRe.firstMatch(s);
  if (d != null) {
    return _dayNumber(
        int.parse(d[1]!), int.parse(d[2]!), int.parse(d[3]!));
  }
  final t = _dateTimeRe.firstMatch(s);
  if (t == null) return null;
  if (int.parse(t[4]!) > 23 || int.parse(t[5]!) > 59) return null;
  final offsetRaw = t[8];
  // No offset: a wall-clock time in the zone, so its date part.
  if (offsetRaw == null) {
    return _dayNumber(
        int.parse(t[1]!), int.parse(t[2]!), int.parse(t[3]!));
  }
  // Offsets as Postgres / ISO write them: Z, +03, +0300, +03:00.
  final String offset;
  if (offsetRaw == 'Z') {
    offset = 'Z';
  } else {
    final minutes = offsetRaw.substring(3).replaceAll(':', '');
    offset = '${offsetRaw.substring(0, 3)}:${minutes.isEmpty ? '00' : minutes}';
  }
  final iso = '${t[1]}-${t[2]}-${t[3]}T${t[4]}:${t[5]}${t[6] ?? ':00'}$offset';
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) return null;
  return _dayOfInstant(parsed.millisecondsSinceEpoch, loc);
}

/// A whole number of days 0..[kDateConditionMaxDays], or null.
int? conditionDays(Object? value) {
  num? n;
  if (value is num) {
    n = value;
  } else if (value is String && RegExp(r'^\s*\d{1,5}\s*$').hasMatch(value)) {
    n = num.parse(value.trim());
  }
  if (n == null || !n.isFinite || n != n.truncate()) return null;
  final i = n.toInt();
  return i >= 0 && i <= kDateConditionMaxDays ? i : null;
}

/// The two ends of a `date_between` value (list or `"a,b"`), or null.
(Object?, Object?)? _betweenEnds(Object? value) {
  if (value is List && value.length == 2) return (value[0], value[1]);
  if (value is String) {
    final p = value.split(',').map((x) => x.trim()).toList();
    if (p.length == 2) return (p[0], p[1]);
  }
  return null;
}

/// Whether a field value meets a date condition. Unknown operator, missing /
/// unreadable field or value: false.
///
/// [now] is the evaluation instant ([DateTime.now] by default); [timeZone]
/// defaults to the tenant's zone ([AppClock.zoneName]) and falls back to
/// [kDefaultConditionTimeZone] when unknown.
bool evaluateDateCondition(
  Object? fieldValue,
  String? operator,
  Object? value, {
  DateTime? now,
  String? timeZone,
}) {
  if (operator == null || !isDateConditionOperator(operator)) return false;
  final at = now ?? DateTime.now();
  final loc = _location(conditionTimeZone(timeZone ?? AppClock.zoneName))!;
  final day = _conditionDay(fieldValue, loc, at);
  if (day == null) return false;
  final today = _dayOfInstant(at.millisecondsSinceEpoch, loc);
  if (today == null) return false;
  switch (operator) {
    case 'date_is_today':
      return day == today;
    case 'date_before':
    case 'date_after':
    case 'date_on':
      final ref = _conditionDay(value, loc, at);
      if (ref == null) return false;
      if (operator == 'date_before') return day < ref;
      if (operator == 'date_after') return day > ref;
      return day == ref;
    case 'date_between':
      final ends = _betweenEnds(value);
      final a = ends == null ? null : _conditionDay(ends.$1, loc, at);
      final b = ends == null ? null : _conditionDay(ends.$2, loc, at);
      if (a == null || b == null) return false;
      return day >= (a < b ? a : b) && day <= (a < b ? b : a);
    case 'date_within_last_days':
      final n = conditionDays(value);
      return n != null && day <= today && day >= today - n;
    case 'date_within_next_days':
      final n = conditionDays(value);
      return n != null && day >= today && day <= today + n;
    case 'date_older_than_days':
      final n = conditionDays(value);
      return n != null && day < today - n;
  }
  return false;
}
