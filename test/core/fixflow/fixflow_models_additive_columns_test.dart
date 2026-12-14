import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// 2026-12-14 additive DB columns: rows without them must parse exactly as
/// before, rows with them expose optional values.
void main() {
  const ticketBase = {'id': 't1', 'subject': 's', 'status': 'OPEN'};

  group('tickets.scheduled_start / scheduled_end (G3)', () {
    test('absent → null', () {
      final t = FixflowTicket.fromJson({...ticketBase});
      expect(t.scheduledStart, isNull);
      expect(t.scheduledEnd, isNull);
    });

    test('present → DateTime; invalid → null (no throw)', () {
      final t = FixflowTicket.fromJson({
        ...ticketBase,
        'scheduled_start': '2026-12-15T08:00:00+00:00',
        'scheduled_end': '2026-12-15T10:30:00+00:00',
      });
      expect(t.scheduledStart!.toUtc(), DateTime.utc(2026, 12, 15, 8));
      expect(t.scheduledEnd!.toUtc(), DateTime.utc(2026, 12, 15, 10, 30));
      final bad = FixflowTicket.fromJson({...ticketBase, 'scheduled_end': 'x'});
      expect(bad.scheduledEnd, isNull);
    });
  });

  group('maintenances.scheduled_end (G3)', () {
    const base = {'id': 'm1', 'name': 'n', 'status': 'PLANNED'};
    test('absent → null; present → DateTime', () {
      expect(FixflowMaintenance.fromJson({...base}).scheduledEnd, isNull);
      final m = FixflowMaintenance.fromJson(
          {...base, 'scheduled_end': '2026-12-20T00:00:00Z'});
      expect(m.scheduledEnd!.toUtc(), DateTime.utc(2026, 12, 20));
    });
  });

  group('worklogs.billable (G10)', () {
    test('absent / null → false; true → true', () {
      expect(FixflowWorklog.fromJson({'id': 'w', 'time_spent': 30}).billable,
          isFalse);
      expect(FixflowWorklog.fromJson({'id': 'w', 'billable': null}).billable,
          isFalse);
      expect(FixflowWorklog.fromJson({'id': 'w', 'billable': true}).billable,
          isTrue);
    });
  });

  group('PpmTimesheetErrors', () {
    test('isLocked: message text (SQLSTATE covered in worklog_service_test)',
        () {
      expect(PpmTimesheetErrors.lockedKey, 'ppm.timesheet.locked');
      expect(PpmTimesheetErrors.isLocked(Exception('x ppm_timesheet_locked')),
          isTrue);
      expect(PpmTimesheetErrors.isLocked(Exception('other')), isFalse);
      expect(PpmTimesheetErrors.isLocked(null), isFalse);
    });

    test('fallback text without a locale service', () {
      expect(PpmTimesheetErrors.lockedText(), contains('timesheet week'));
    });

    test('week_start parsed from DETAIL', () {
      expect(
          PpmTimesheetErrors.weekStart(
              Exception('DETAIL: week_start=2026-12-07')),
          '2026-12-07');
      expect(PpmTimesheetErrors.weekStart(Exception('none')), isNull);
    });
  });
}
