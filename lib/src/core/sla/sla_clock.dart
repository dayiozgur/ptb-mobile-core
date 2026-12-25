import 'package:timezone/timezone.dart' as tz;

import '../localization/translate_or.dart';
import '../time/app_clock.dart';

/// How long is left until the SLA of a record is broken. The arithmetic of the
/// web (`libs/@ptb/sla/src/lib/sla-clock.ts`, `sla-business-hours.ts`), of
/// `fn_sla_levels` and of the `sla-check` function; all of them run the same
/// vectors (`test/fixtures/sla-*.json`, copied from `supabase/tests/fixtures`).
enum SlaLevel { onTrack, warning, breached }

/// Tenant that holds the default definitions every other tenant may read.
const String kSlaSystemTenantId = '00000000-0000-0000-0000-000000000000';

/// A row of `sla_definitions`.
class SlaDefinition {
  const SlaDefinition({
    required this.id,
    required this.tenantId,
    required this.entityType,
    required this.priorityCode,
    required this.resolutionHours,
    this.businessHoursOnly = false,
    this.businessStart = '09:00',
    this.businessEnd = '18:00',
    this.businessDays = const [1, 2, 3, 4, 5],
    this.active = true,
    this.createdAt = '',
  });

  final String id;
  final String tenantId;
  final String entityType;
  final String priorityCode;
  final double resolutionHours;
  final bool businessHoursOnly;
  final String businessStart;
  final String businessEnd;

  /// ISO weekdays; 7 and 0 both mean Sunday.
  final List<int> businessDays;
  final bool active;
  final String createdAt;

  static String _text(Object? v, String fallback) {
    final s = v?.toString() ?? '';
    return s.isEmpty ? fallback : s;
  }

  factory SlaDefinition.fromJson(Map<String, dynamic> r) => SlaDefinition(
        id: _text(r['id'], ''),
        tenantId: _text(r['tenant_id'], ''),
        entityType: _text(r['entity_type'], ''),
        priorityCode: _text(r['priority_code'], ''),
        resolutionHours:
            double.tryParse('${r['resolution_time_hours']}') ?? 0,
        businessHoursOnly: r['business_hours_only'] == true,
        businessStart: _text(r['business_hours_start'], '09:00'),
        businessEnd: _text(r['business_hours_end'], '18:00'),
        businessDays: r['business_days'] is List
            ? [
                for (final d in r['business_days'] as List)
                  if (int.tryParse('$d') != null) int.parse('$d'),
              ]
            : const [1, 2, 3, 4, 5],
        active: r['active'] == true,
        createdAt: _text(r['created_at'], ''),
      );

  /// The definition a record uses: the tenant's own active row for this type
  /// and priority, else the default of the system tenant, else none. The later
  /// row wins where a tenant has two (web `slaDefinitionPicker`).
  static SlaDefinition? pick(
    Iterable<SlaDefinition> rows, {
    required String? tenantId,
    required String entityType,
    required String? priority,
  }) {
    // work_requests and maintenances store the priority in upper case.
    final code = priority?.trim().toLowerCase() ?? '';
    if (tenantId == null || tenantId.isEmpty || code.isEmpty) return null;
    SlaDefinition? own, system;
    for (final r in rows) {
      if (!r.active ||
          r.entityType != entityType ||
          r.priorityCode.trim().toLowerCase() != code) {
        continue;
      }
      if (r.tenantId == tenantId) {
        if (own == null || r._comesBefore(own)) own = r;
      } else if (r.tenantId == kSlaSystemTenantId) {
        if (system == null || r._comesBefore(system)) system = r;
      }
    }
    return own ?? system;
  }

  bool _comesBefore(SlaDefinition other) => createdAt == other.createdAt
      ? id.compareTo(other.id) < 0
      : createdAt.compareTo(other.createdAt) > 0;

  /// Hours of this definition's clock between two instants, on the wall clock
  /// of [zone] (null = the zone of the workspace).
  double hoursBetween(DateTime from, DateTime to, {String? zone}) =>
      businessHoursOnly
          ? slaBusinessHours(from, to,
              start: businessStart,
              end: businessEnd,
              days: businessDays,
              zone: zone)
          : to.difference(from).inMicroseconds / Duration.microsecondsPerHour;

  /// Where the clock that started at [from] stands at [now].
  SlaStatus statusAt(DateTime from, DateTime now, {String? zone}) =>
      SlaStatus._(hoursBetween(from, now, zone: zone), this);
}

/// When the clock of a record starts; null while it has not started. A
/// maintenance is planned ahead: it runs from its planned time, everything
/// else from its creation (web `slaClockStart`).
DateTime? slaClockStart({
  required bool isMaintenance,
  required DateTime? createdAt,
  required DateTime? scheduledAt,
  required DateTime now,
}) {
  if (!isMaintenance || scheduledAt == null) return createdAt;
  return scheduledAt.isAfter(now) ? null : scheduledAt;
}

/// A running clock.
class SlaStatus {
  SlaStatus._(this.elapsedHours, SlaDefinition definition)
      : slaHours = definition.resolutionHours,
        _workingTime = definition.businessHoursOnly;

  final double elapsedHours;
  final double slaHours;
  final bool _workingTime;

  /// Negative = broken since.
  double get remainingHours => slaHours - elapsedHours;

  double get percentage => slaHours > 0 ? elapsedHours / slaHours * 100 : 100;

  SlaLevel get level => percentage >= 100
      ? SlaLevel.breached
      : percentage >= 75
          ? SlaLevel.warning
          : SlaLevel.onTrack;

  /// "3h 20m left", in the words of the web (`fixflow.sla.time.*`). Working
  /// time says so and is never written in days: a day of 24 working hours
  /// would mislead.
  String get text {
    final total = (remainingHours.abs() * 60).round();
    final days = _workingTime ? 0 : total ~/ 1440;
    final hours = _workingTime ? total ~/ 60 : total % 1440 ~/ 60;
    final minutes = total % 60;
    final late = level == SlaLevel.breached;
    final unit = days > 0
        ? 'd'
        : hours > 0
            ? 'h'
            : 'm';
    final amount = switch (unit) {
      'd' => '{{days}}d {{hours}}h',
      'h' when _workingTime => '{{hours}} business h {{minutes}} min',
      'h' => '{{hours}}h {{minutes}}m',
      _ when _workingTime => '{{minutes}} business min',
      _ => '{{minutes}}m',
    };
    return tOr(
      'fixflow.sla.time.${late ? 'overdue' : 'remaining'}_'
      '${_workingTime ? 'b' : ''}$unit',
      '$amount ${late ? 'overdue' : 'left'}',
      params: {'days': days, 'hours': hours, 'minutes': minutes},
    );
  }
}

/// Hours of [from]..[to] inside [start]-[end] on the listed weekdays. The
/// window of each calendar day is an instant in the zone first, so a day on
/// which the clocks change counts what it really had.
double slaBusinessHours(
  DateTime from,
  DateTime to, {
  String start = '09:00',
  String end = '18:00',
  List<int> days = const [1, 2, 3, 4, 5],
  String? zone,
}) {
  final open = _minutes(start), close = _minutes(end);
  if (close <= open || !to.isAfter(from)) return 0;
  final wanted = {for (final d in days) d == 0 ? DateTime.sunday : d};
  final location = AppClock.location(zone);
  final first = tz.TZDateTime.from(from, location);
  final last = tz.TZDateTime.from(to, location);
  final lastDay = DateTime.utc(last.year, last.month, last.day);
  var day = DateTime.utc(first.year, first.month, first.day);
  final cap = day.add(const Duration(days: 3660)); // as the SQL function
  var total = Duration.zero;
  while (!day.isAfter(lastDay) && !day.isAfter(cap)) {
    if (wanted.contains(day.weekday)) {
      DateTime at(int minutes) => tz.TZDateTime(
          location, day.year, day.month, day.day, 0, minutes);
      final opens = at(open), closes = at(close);
      final a = opens.isAfter(from) ? opens : from;
      final b = closes.isBefore(to) ? closes : to;
      if (b.isAfter(a)) total += b.difference(a);
    }
    day = day.add(const Duration(days: 1));
  }
  return total.inMicroseconds / Duration.microsecondsPerHour;
}

int _minutes(String hhmm) {
  final p = hhmm.split(':');
  return (int.tryParse(p.first) ?? 0) * 60 +
      (p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0);
}
