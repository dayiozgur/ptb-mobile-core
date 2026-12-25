import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/menu_shell_harness.dart' show MemoryCache;
import '../../helpers/supabase_fakes.dart';

/// The server answers NULL for a rate it cannot know: a period without a
/// resolved alarm has no mean, a device that sent nothing has no alarm-free
/// share. The phone keeps it apart from 0.
void main() {
  late SupabaseHarness server;
  late MemoryCache cache;
  late AlarmService alarms;

  setUp(() {
    server = SupabaseHarness()..stubCurrentUser(id: 'u-1');
    cache = MemoryCache();
    alarms = AlarmService(supabase: server.client, cacheManager: cache)
      ..setTenant('tenant-a');
  });

  Map<String, dynamic> summary({int resolved = 0, Object? hours}) => {
        'total_alarms': 4,
        'active_alarms': 4,
        'resolved_alarms': resolved,
        'avg_resolution_hours': hours,
      };

  group('mean time to resolve', () {
    test('the row itself keeps "none" apart from 0 hours', () {
      double? hours(Object? h) =>
          AlarmKpiSummary.fromRow(summary(hours: h)).avgResolutionHours;
      expect(hours(null), isNull);
      expect(hours('0.000'), 0);
    });

    test('no resolved alarm: none, also from the device', () async {
      server.stubRpc('fn_pms_kpi_summary', result: [summary()]);
      final stats = await alarms.getMttrStats();
      expect(stats.overallMttr, isNull);
      expect(stats.overallMttrFormatted, '—');

      clearInteractions(server.client);
      final kept = await alarms.getMttrStats();
      expect(kept.overallMttr, isNull);
      expect(kept.overallMttrFormatted, '—');
      verifyNever(() => server.client
          .rpc<dynamic>('fn_pms_kpi_summary', params: any(named: 'params')));
    });

    test('a server that still answers 0 for "none"', () async {
      server.stubRpc('fn_pms_kpi_summary', result: [summary(hours: 0)]);
      expect((await alarms.getMttrStats()).overallMttr, isNull);
    });

    test('a mean of 0 is a mean', () async {
      server.stubRpc('fn_pms_kpi_summary',
          result: [summary(resolved: 2, hours: '0.000')]);
      final stats = await alarms.getMttrStats();
      expect(stats.overallMttr, Duration.zero);
      expect(stats.overallMttrFormatted, '0dk');
    });

    test('a mean', () async {
      server.stubRpc('fn_pms_kpi_summary',
          result: [summary(resolved: 2, hours: '1.500')]);
      expect((await alarms.getMttrStats()).overallMttr,
          const Duration(minutes: 90));
    });

    test('one site without a resolved alarm: none', () async {
      server.stubFrom('alarm_histories', result: <Map<String, dynamic>>[]);
      final stats = await alarms.getMttrStats(siteId: 's-1');
      expect(stats.overallMttr, isNull);
      expect(stats.totalAlarmCount, 0);
    });
  });

  test('alarm-free share: NULL, 0 and 97.5 are three answers', () async {
    server.stubRpc('fn_pms_controller_uptime', result: [
      {'controller_id': 'c-1', 'controller_name': 'Silent', 'alarm_count': 1, 'availability_pct': null, 'observed_pct': 0},
      {'controller_id': 'c-2', 'controller_name': 'Always', 'alarm_count': 1, 'availability_pct': 0, 'observed_pct': '100'},
      {'controller_id': 'c-3', 'controller_name': 'Good', 'alarm_count': 1, 'availability_pct': '97.5'},
    ]);
    final rows = await alarms.getControllerUptime();
    expect([for (final r in rows) r.availabilityPct], [null, 0, 97.5]);
    expect([for (final r in rows) r.observedPct], [0, 100, null]);
  });
}
