import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_pms/features/kpi/screens/kpi_screen.dart';

import 'helpers/pms_fakes.dart';

/// "Not known" is written as such: the server answers NULL for a period
/// without a resolved alarm and for a device that sent nothing. The phone
/// printed "0.0 sa" and a red "0.0%".
void main() {
  late MockAlarmService alarms;

  setUp(() async {
    await sl.reset();
    registerFake<LocalizationService>(fakeLocalization(const {
      'common.no_data': 'Veri yok (ort.)',
      'pms.alarm_free.no_data': 'Veri yok',
      'pms.alarm_free.observed': 'dönemin {pct} bölümünde veri var',
      'kpi.hours_short': '{value} sa',
    }));
    final tenant = MockTenantService();
    when(() => tenant.currentTenantId).thenReturn('t1');
    registerFake<TenantService>(tenant);
    final org = MockOrganizationService();
    when(() => org.currentOrganizationId).thenReturn(null);
    registerFake<OrganizationService>(org);
    alarms = MockAlarmService();
    when(() => alarms.setTenant(any())).thenReturn(null);
    when(() => alarms.getProviderHealth(days: any(named: 'days')))
        .thenAnswer((_) async => const []);
    registerFake<AlarmService>(alarms);
  });
  tearDown(sl.reset);

  Future<void> show(
    WidgetTester tester,
    Map<String, dynamic> summary, [
    List<Map<String, dynamic>> devices = const [],
  ]) async {
    when(() => alarms.getKpiSummary(days: any(named: 'days')))
        .thenAnswer((_) async => AlarmKpiSummary.fromRow(summary));
    when(() => alarms.getControllerUptime(days: any(named: 'days')))
        .thenAnswer((_) async => devices.map(ControllerUptime.fromRow).toList());
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrap(const KpiScreen()));
    await tester.pumpAndSettle();
  }

  testWidgets('nothing resolved: no mean; with a mean: hours', (tester) async {
    await show(tester, {'resolved_alarms': 0, 'avg_resolution_hours': null});
    expect(find.text('Veri yok (ort.)'), findsOneWidget);
    expect(find.text('0.0 sa'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await show(tester, {'resolved_alarms': 3, 'avg_resolution_hours': '2.25'});
    expect(find.text('Veri yok (ort.)'), findsNothing);
    expect(find.text('2.3 sa'), findsOneWidget);
  });

  // The function answers NULL then (20261020085236, `avg(…) FILTER (WHERE
  // end_time IS NOT NULL …)` over the rows `resolved_alarms` counts); a mean
  // of nothing is not shown either if a server ever sends one.
  testWidgets('0 resolved alarms have no mean, whatever is sent',
      (tester) async {
    await show(tester, {'resolved_alarms': 0, 'avg_resolution_hours': 0});
    expect(find.text('Veri yok (ort.)'), findsOneWidget);
    expect(find.text('0.0 sa'), findsNothing);
  });

  testWidgets('a silent device is neither good nor bad', (tester) async {
    await show(tester, {}, [
      {'controller_id': 'c1', 'controller_name': 'Silent', 'alarm_count': 1, 'availability_pct': null, 'observed_pct': 0},
      {'controller_id': 'c2', 'controller_name': 'Red', 'alarm_count': 9, 'availability_pct': '0', 'observed_pct': '100'},
      {'controller_id': 'c3', 'controller_name': 'Half', 'alarm_count': 1, 'availability_pct': '99.5', 'observed_pct': '40'},
    ]);
    Color? colour(String text) =>
        tester.widget<Text>(find.text(text)).style?.color;
    expect(find.text('Veri yok'), findsOneWidget);
    expect(colour('Veri yok'), isNot(AppColors.error));
    expect(colour('0.0%'), AppColors.error);
    expect(colour('99.5%'), AppColors.success);
    expect(find.text('dönemin 40.0% bölümünde veri var'), findsOneWidget);
  });
}
