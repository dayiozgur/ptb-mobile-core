import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _MockStatus extends Mock implements FixflowStatusService {}

class _MockTickets extends Mock implements FixflowTicketService {}

class _MockSync extends Mock implements OfflineSyncService {}

class _MockWrites extends Mock implements FixflowJobWrites {}

/// FixFlow ticket detail while offline, WITH the durable write queue: a
/// status change is kept as a request (sent on reconnect, decided by the
/// server) and the ticket shows that it waits. Labour, parts and photos are
/// kept, too.
void main() {
  late _MockStatus status;
  late _MockTickets tickets;
  late _MockSync sync;
  late List<PendingOperation> waiting;

  const toInProgress = FixflowTransition(
    id: 'tr1',
    toStatus: FixflowStatus(code: 'in_progress', name: 'In progress', sortOrder: 2),
  );

  const toDone = FixflowTransition(
    id: 'tr2',
    toStatus: FixflowStatus(code: 'done', name: 'Done', sortOrder: 3),
  );

  const ticket = FixflowTicket(
    id: 'tk1',
    code: 'TKT-0007',
    subject: '[AI-TEST] Chiller fault',
    status: 'assigned',
  );

  setUp(() async {
    await sl.reset();
    status = _MockStatus();
    tickets = _MockTickets();
    sync = _MockSync();
    waiting = [];
    when(() => sync.isInitialized).thenReturn(true);
    when(() => sync.operationCompletedStream)
        .thenAnswer((_) => const Stream<PendingOperation>.empty());
    when(() => sync.operationRejectedStream)
        .thenAnswer((_) => const Stream<RejectedOperation>.empty());
    sl.registerSingleton<OfflineSyncService>(sync);
    FixflowServices.override(status: status, tickets: tickets);

    when(() => status.catalog(any())).thenAnswer((_) async =>
        FixflowStatusCatalog(const [
          FixflowStatus(code: 'assigned', name: 'Assigned', sortOrder: 1),
          FixflowStatus(code: 'in_progress', name: 'In progress', sortOrder: 2),
        ]));
    // No connection: the live read fails, the saved copy is shown.
    when(() => tickets.getTicket('tk1')).thenThrow(Exception('no network'));
    when(() => tickets.cachedTicket('tk1')).thenAnswer((_) async =>
        FixflowCached(ticket, DateTime.utc(2026, 12, 3, 8)));
    // The rules as last seen (the service answers them from its cache).
    when(() => status.availableTransitions('ticket', 'assigned'))
        .thenAnswer((_) async => const [toInProgress]);
    when(() => status.availableTransitions('ticket', 'in_progress'))
        .thenAnswer((_) async => const [toDone]);
    when(() => status.pendingTransitions('tk1'))
        .thenAnswer((_) async => List.of(waiting));
  });

  tearDown(() async {
    FixflowServices.reset();
    await sl.reset();
  });

  testWidgets('offline: a status change is queued as a request and shown as '
      'waiting; the next one starts where it ends', (tester) async {
    when(() => status.requestTransition(
          entityType: any(named: 'entityType'),
          entityId: any(named: 'entityId'),
          fromStatus: any(named: 'fromStatus'),
          toStatus: any(named: 'toStatus'),
          toStatusName: any(named: 'toStatusName'),
          comment: any(named: 'comment'),
          label: any(named: 'label'),
        )).thenAnswer((_) async {
      waiting = [
        PendingOperation(
          id: 'op1',
          type: PendingOperationType.update,
          entityType: kFixflowTransitionOpType,
          entityId: 'tk1',
          data: const {'toStatus': 'in_progress', 'toStatusName': 'In progress'},
          createdAt: DateTime.utc(2026, 12, 3, 9),
        ),
      ];
      return true;
    });

    await tester.pumpWidget(const MaterialApp(
        home: FixflowTicketDetailScreen(ticketId: 'tk1', showComments: false)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fixflow_offline_banner')), findsOneWidget);
    expect(find.byKey(const Key('fixflow_pending_banner')), findsNothing);

    await tester.tap(find.byKey(const Key('fixflow_change_status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('In progress').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('fixflow_transition_comment')),
        '[AI-TEST] on my way');
    await tester.tap(find.byKey(const Key('fixflow_transition_confirm')));
    await tester.pumpAndSettle();

    verify(() => status.requestTransition(
          entityType: 'ticket',
          entityId: 'tk1',
          fromStatus: 'assigned', // the status the technician was looking at
          toStatus: 'in_progress',
          toStatusName: 'In progress',
          comment: '[AI-TEST] on my way',
          label: 'TKT-0007',
        )).called(1);
    // Never the direct call, never a write to the status column.
    verifyNever(() => status.executeTransition(
          entityType: any(named: 'entityType'),
          entityId: any(named: 'entityId'),
          toStatus: any(named: 'toStatus'),
          comment: any(named: 'comment'),
        ));
    expect(find.textContaining('Saved on this device'), findsOneWidget);
    expect(find.byKey(const Key('fixflow_pending_banner')), findsOneWidget);
    expect(find.text('Waiting to be sent: status change to "In progress".'),
        findsOneWidget);

    // The next step starts where the waiting one ends.
    ScaffoldMessenger.of(tester.element(find.byType(FixflowTicketDetailScreen)))
        .clearSnackBars();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fixflow_change_status')));
    await tester.pumpAndSettle();
    expect(find.descendant(
        of: find.byType(BottomSheet), matching: find.text('In progress')),
        findsNothing);
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fixflow_transition_confirm')));
    await tester.pumpAndSettle();
    verify(() => status.requestTransition(
          entityType: 'ticket',
          entityId: 'tk1',
          fromStatus: 'in_progress',
          toStatus: 'done',
          toStatusName: 'Done',
          comment: '',
          label: 'TKT-0007',
        )).called(1);
  });

  testWidgets('offline: labour is kept, with the day of the work',
      (tester) async {
    final writes = _MockWrites();
    when(() => writes.canHold).thenReturn(true);
    when(() => writes.waiting(any(), any()))
        .thenAnswer((_) async => List.of(waiting));
    FixflowServices.override(writes: writes);
    when(() => writes.logWork(
          entityType: any(named: 'entityType'),
          id: any(named: 'id'),
          minutes: any(named: 'minutes'),
          day: any(named: 'day'),
          description: any(named: 'description'),
          code: any(named: 'code'),
        )).thenAnswer((_) async {
      waiting = [
        PendingOperation(
          id: 'op2',
          type: PendingOperationType.create,
          entityType: kFixflowWorklogOpType,
          entityId: 'tk1',
          data: const {'minutes': 20},
          typed: '20 min\n[AI-TEST] cleaned',
          createdAt: DateTime.utc(2026, 12, 3, 9),
        ),
      ];
      return true;
    });
    when(() => status.pendingTransitions('tk1'))
        .thenAnswer((_) async => const []);

    await tester.pumpWidget(const MaterialApp(
        home: FixflowTicketDetailScreen(ticketId: 'tk1', showComments: false)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('fixflow_log_work')));
    await tester.tap(find.byKey(const Key('fixflow_log_work')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('fixflow_worklog_minutes')), '20');
    await tester.enterText(
        find.byKey(const Key('fixflow_worklog_desc')), '[AI-TEST] cleaned');
    await tester.tap(find.byKey(const Key('fixflow_worklog_save')));
    await tester.pumpAndSettle();

    verify(() => writes.logWork(
          entityType: 'ticket',
          id: 'tk1',
          minutes: 20,
          day: AppClock.todayDate(),
          description: '[AI-TEST] cleaned',
          code: 'TKT-0007',
        )).called(1);
    expect(find.textContaining('Kept on this phone. It is sent'), findsOneWidget);
    expect(find.byKey(const ValueKey('fixflow_waiting_op2')), findsOneWidget);
    expect(find.textContaining('[AI-TEST] cleaned'), findsOneWidget);
  });

  testWidgets('a request that gave up after its retries is shown as such',
      (tester) async {
    waiting = [
      PendingOperation(
        id: 'op1',
        type: PendingOperationType.update,
        entityType: kFixflowTransitionOpType,
        entityId: 'tk1',
        data: const {'toStatus': 'in_progress', 'toStatusName': 'In progress'},
        createdAt: DateTime.utc(2026, 12, 3, 9),
        retryCount: OfflineSyncService.maxRetries,
        status: PendingOperationStatus.failed,
      ),
    ];
    await tester.pumpWidget(const MaterialApp(
        home: FixflowTicketDetailScreen(ticketId: 'tk1', showComments: false)));
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be sent yet'), findsOneWidget);
  });
}
