import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _MockPlan extends Mock implements FixflowPlanService {}

class _MockTickets extends Mock implements FixflowTicketService {}

class _MockRequests extends Mock implements FixflowWorkRequestService {}

class _MockStatus extends Mock implements FixflowStatusService {}

/// The page "My plan". Test data is tagged `[AI-TEST]`.
void main() {
  late _MockPlan service;
  late _MockStatus status;
  // 25 December 10:00 in Istanbul.
  final now = DateTime.utc(2026, 12, 25, 7);

  FixflowJob job(String id,
          {String type = FixflowConstants.ticketEntity,
          String status = 'assigned',
          DateTime? start,
          DateTime? end,
          DateTime? due,
          DateTime? created}) =>
      FixflowJob(
        entityType: type,
        id: id,
        code: id.toUpperCase(),
        title: '[AI-TEST] $id',
        status: status,
        priorityCode: 'high',
        priorityName: 'High',
        siteName: 'Store $id',
        start: start,
        end: end,
        dueDate: due,
        createdAt: created ?? now.subtract(const Duration(hours: 1)),
      );

  const sla = SlaDefinition(
    id: 'd',
    tenantId: 't1',
    entityType: 'ticket',
    priorityCode: 'high',
    resolutionHours: 4,
  );

  FixflowPlan plan(List<FixflowJob> jobs, {DateTime? savedAt}) => FixflowPlan(
        jobs: jobs,
        places: const {},
        slaDefinitions: const [sla],
        tenantId: 't1',
        savedAt: savedAt,
      );

  setUp(() async {
    await sl.reset();
    AppClock.setZone('Europe/Istanbul');
    service = _MockPlan();
    status = _MockStatus();
    FixflowServices.override(plan: service, status: status);
    when(() => status.catalog(any())).thenAnswer((i) async =>
        FixflowStatusCatalog([
          FixflowStatus(
              code: 'assigned',
              name: i.positionalArguments.first == 'ticket'
                  ? 'Assigned to you'
                  : 'Planned'),
        ]));
  });
  tearDown(() async {
    FixflowServices.reset();
    AppClock.setZone(null);
    await sl.reset();
  });

  Future<void> pump(WidgetTester tester,
      {Size size = const Size(800, 1600), double text = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(text)),
        child: FixflowMyPlanScreen(clock: () => now),
      ),
    ));
    await tester.pumpAndSettle();
  }

  for (final (name, theme) in [
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    testWidgets('$name: a job soon late is marked and can be read',
        (tester) async {
      when(() => service.load()).thenAnswer((_) async =>
          plan([job('a', created: now.subtract(const Duration(hours: 3, minutes: 30)))]));
      await tester.pumpWidget(MaterialApp(
          theme: theme, home: FixflowMyPlanScreen(clock: () => now)));
      await tester.pumpAndSettle();
      final line = find.text('SLA: 30m left');
      final color = tester.widget<Text>(line).style!.color ??
          theme.textTheme.bodyMedium!.color!;
      final a = color.computeLuminance(),
          b = theme.colorScheme.surface.computeLuminance();
      final ratio = a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
      expect(ratio, greaterThanOrEqualTo(4.5));
      expect(tester.widget<Icon>(find.byIcon(Icons.timer_outlined)).color,
          AppColors.warning);
    });
  }

  double y(WidgetTester tester, String key) =>
      tester.getTopLeft(find.byKey(ValueKey(key))).dy;

  testWidgets('a row says what, where, when, how urgent and what is left',
      (tester) async {
    when(() => service.load()).thenAnswer((_) async => plan([
          job('a',
              start: DateTime.utc(2026, 12, 25, 11),
              end: DateTime.utc(2026, 12, 25, 12, 30)),
        ]));
    await pump(tester);
    for (final text in [
      'Today (1)',
      '[AI-TEST] a',
      'Store a',
      '14:00 – 15:30', // the hour of the workspace, not of the phone
      'SLA: 3h 0m left',
      'High',
      'Assigned to you',
      'A',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.byType(SavedAnswerBanner), findsNothing);
  });

  testWidgets('running, late, today by hour, next', (tester) async {
    when(() => service.load()).thenAnswer((_) async => plan([
          job('next', start: DateTime.utc(2026, 12, 26, 6)),
          job('t2', start: DateTime.utc(2026, 12, 25, 12)),
          job('t1',
              type: FixflowConstants.maintenanceEntity,
              start: DateTime.utc(2026, 12, 25, 8)),
          job('late', due: DateTime.utc(2026, 12, 25, 6)),
          job('run', status: 'in_progress'),
        ]));
    await pump(tester);
    final order = [
      'fixflow_plan_group_running',
      'fixflow_plan_ticket_run',
      'fixflow_plan_group_late',
      'fixflow_plan_ticket_late',
      'fixflow_plan_group_today',
      'fixflow_plan_maintenance_t1',
      'fixflow_plan_ticket_t2',
      'fixflow_plan_group_later',
      'fixflow_plan_ticket_next',
    ].map((k) => y(tester, k)).toList();
    expect(order, [...order]..sort());
    expect(find.text('Was due 09:00'), findsOneWidget);
    expect(find.textContaining('26'), findsOneWidget);
    expect(find.text('Planned'), findsOneWidget); // the maintenance's words
  });

  testWidgets('a kept answer says so and how old it is', (tester) async {
    when(() => service.load()).thenAnswer((_) async => plan([job('a')],
        savedAt: now.subtract(const Duration(hours: 5))));
    await pump(tester);
    expect(
        find.text('No connection. Saved on this phone 5 hours ago '
            '(25.12.2026 05:00); it may have changed since.'),
        findsOneWidget);
    expect(find.text('[AI-TEST] a'), findsOneWidget);
  });

  testWidgets('no answer and nothing kept: an error, not an empty day',
      (tester) async {
    when(() => service.load()).thenThrow(const SocketException('gone'));
    await pump(tester);
    expect(find.text('Could not load'), findsOneWidget);
    expect(find.text('No open jobs'), findsNothing);
    when(() => service.load()).thenAnswer((_) async => plan(const []));
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('No open jobs'), findsOneWidget);
  });

  testWidgets('a refresh that fails is said; the plan stays', (tester) async {
    when(() => service.load()).thenAnswer((_) async => plan([job('a')]));
    await pump(tester);
    when(() => service.load()).thenThrow(StateError('refused'));
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('[AI-TEST] a'), findsOneWidget);
    expect(find.byKey(const Key('fixflow_plan_refresh_failed')),
        findsOneWidget);
  });

  testWidgets('usable at 320 px with letters twice as big', (tester) async {
    final handle = tester.ensureSemantics();
    when(() => service.load()).thenAnswer((_) async => plan([
          job('a',
              start: DateTime.utc(2026, 12, 26, 11),
              end: DateTime.utc(2026, 12, 27, 12),
              due: DateTime.utc(2026, 12, 25, 6)),
        ], savedAt: now.subtract(const Duration(days: 2))));
    await pump(tester, size: const Size(320, 900), text: 2);
    expect(tester.takeException(), isNull);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('its address, and the tile of the dashboard', (tester) async {
    expect(
        fixflowResolve(const MenuItem(
            itemKey: 'k', title: 'x', path: '/fixflow/my-plan')),
        isA<FixflowMyPlanScreen>());
    when(() => service.load()).thenAnswer((_) async => plan([job('a')]));
    FixflowServices.override(
        tickets: _MockTickets(), workRequests: _MockRequests());
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: const FixflowDashboardScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My plan'));
    await tester.pumpAndSettle();
    expect(find.byType(FixflowMyPlanScreen), findsOneWidget);
  });
}
