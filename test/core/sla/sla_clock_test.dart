import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// The phone counts an SLA as the web, the database and `sla-check` do: the
/// vectors are theirs (`supabase/tests/fixtures`).
void main() {
  Map<String, dynamic> fixture(String name) =>
      jsonDecode(File('test/fixtures/$name').readAsStringSync())
          as Map<String, dynamic>;
  List<int> days(Object? v) => [for (final d in v as List) d as int];

  tearDown(() => AppClock.setZone(null));

  final hours = fixture('sla-business-hours-vectors.json');
  group('business hours', () {
    for (final v in (hours['vectors'] as List).cast<Map<String, dynamic>>()) {
      test(v['name'], () {
        expect(
            slaBusinessHours(DateTime.parse('${v['start']}'),
                DateTime.parse('${v['end']}'),
                start: '${v['bhStart']}',
                end: '${v['bhEnd']}',
                days: days(v['days']),
                zone: '${v['timeZone']}'),
            closeTo(v['hours'] as num, 1e-9));
      });
    }

    test('the zone of the workspace when none is named', () {
      double read() => slaBusinessHours(DateTime.utc(2026, 11, 9, 8),
          DateTime.utc(2026, 11, 9, 14, 30));
      AppClock.setZone('America/New_York');
      expect(read(), 0.5);
      AppClock.setZone('Europe/Istanbul');
      expect(read(), 6.5);
    });
  });

  SlaDefinition definition(Map<String, dynamic> v) => SlaDefinition(
        id: 'd',
        tenantId: 't',
        entityType: 'ticket',
        priorityCode: 'high',
        resolutionHours: (v['slaHours'] as num).toDouble(),
        businessHoursOnly: v['businessHoursOnly'] == true,
        businessStart: '${v['bhStart']}',
        businessEnd: '${v['bhEnd']}',
        businessDays: days(v['days']),
      );

  final levels = fixture('sla-levels-vectors.json');
  group('levels', () {
    for (final v in (levels['vectors'] as List).cast<Map<String, dynamic>>()) {
      test(v['name'], () {
        AppClock.setZone(v['tenantZone'] as String?);
        final s = definition(v).statusAt(DateTime.parse('${v['createdAt']}'),
            DateTime.parse('${v['now']}'));
        expect(s.elapsedHours, closeTo(v['elapsed'] as num, 1e-9));
        expect(
            s.level,
            {
              'on_track': SlaLevel.onTrack,
              'warning': SlaLevel.warning,
              'breached': SlaLevel.breached,
            }[v['level']]);
      });
    }
  });

  final defaults = fixture('sla-default-cases.json');
  group('which definition', () {
    const owner = {
      'own': 'tenant-own',
      'system': kSlaSystemTenantId,
      'other': 'tenant-other',
    };
    for (final c in (defaults['cases'] as List).cast<Map<String, dynamic>>()) {
      test(c['name'], () {
        final rows = [
          for (final (i, r)
              in (c['rows'] as List).cast<Map<String, dynamic>>().indexed)
            SlaDefinition.fromJson({
              'id': '$i',
              'tenant_id': owner[r['owner']],
              'entity_type': r['entityType'] ?? r['type'] ?? 'ticket',
              'priority_code': r['priority'] ?? 'high',
              'resolution_time_hours': r['hours'],
              'active': r['active'] ?? true,
              'created_at': r['createdAt'] ?? r['created_at'] ?? '2026-01-01',
            }),
        ];
        final d = SlaDefinition.pick(rows,
            tenantId: owner['own'], entityType: 'ticket', priority: 'HIGH');
        expect(d?.resolutionHours, c['hours']);
        expect(d?.tenantId, c['source'] == null ? isNull : owner[c['source']]);
      });
    }

    test('of two own rows the later one, then the smaller id', () {
      SlaDefinition row(String id, String at, num h) => SlaDefinition.fromJson({
            'id': id,
            'tenant_id': 't',
            'entity_type': 'ticket',
            'priority_code': 'low',
            'resolution_time_hours': h,
            'active': true,
            'created_at': at,
          });
      double? hours(List<SlaDefinition> rows) => SlaDefinition.pick(rows,
              tenantId: 't', entityType: 'ticket', priority: ' Low ')
          ?.resolutionHours;
      expect(hours([row('a', '2026-01-01', 1), row('b', '2026-02-01', 2)]), 2);
      expect(hours([row('b', '2026-01-01', 1), row('a', '2026-01-01', 2)]), 2);
      expect(
          SlaDefinition.pick([row('a', '2026-01-01', 1)],
              tenantId: 't', entityType: 'maintenance', priority: 'low'),
          isNull);
    });
  });

  test('the clock of a maintenance starts at its planned time', () {
    final created = DateTime.utc(2026, 12, 1);
    final planned = DateTime.utc(2026, 12, 20, 9);
    DateTime? start(bool maintenance, DateTime? at, DateTime now) =>
        slaClockStart(
            isMaintenance: maintenance,
            createdAt: created,
            scheduledAt: at,
            now: now);
    expect(start(true, planned, DateTime.utc(2026, 12, 20, 8)), isNull);
    expect(start(true, planned, DateTime.utc(2026, 12, 20, 9)), planned);
    expect(start(true, null, DateTime.utc(2026, 12, 20, 8)), created);
    expect(start(false, planned, DateTime.utc(2026, 12, 20, 8)), created);
  });

  group('words', () {
    String text(double sla, Duration elapsed, {bool working = false}) {
      AppClock.setZone('UTC');
      final from = DateTime.utc(2026, 11, 9, 9);
      return definition({
        'slaHours': sla,
        'businessHoursOnly': working,
        'bhStart': '00:00',
        'bhEnd': '23:59',
        'days': [1, 2, 3, 4, 5, 6, 7],
      }).statusAt(from, from.add(elapsed)).text;
    }

    test('what is left, in its largest unit', () {
      expect(text(50, const Duration(hours: 1)), '2d 1h left');
      expect(text(4, const Duration(minutes: 40)), '3h 20m left');
      expect(text(1, const Duration(minutes: 40)), '20m left');
      expect(text(1, const Duration(hours: 1)), '0m overdue');
      expect(text(1, const Duration(hours: 30)), '1d 5h overdue');
    });

    test('working time is said and never written in days', () {
      expect(text(40, const Duration(hours: 1), working: true),
          '39 business h 0 min left');
    });
  });
}
