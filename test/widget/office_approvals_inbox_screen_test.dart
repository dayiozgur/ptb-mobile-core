import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _MockApprovals extends Mock implements OfficeApprovalService {}

/// Widget tests of the office approvals inbox. The service is swapped through
/// [OfficeServices.override]; the locator is empty, so `officeT` falls back
/// to the English literals. All rows are test data, marked [AI-TEST].
void main() {
  late _MockApprovals api;

  final mine = OfficeProposal(
    id: 'req-1',
    actionKey: 'create_ticket',
    summary: '[AI-TEST] Open a ticket for the cold room door',
    agentName: '[AI-TEST] Maintenance agent',
    taskTitle: '[AI-TEST] Morning round',
    createdAt: DateTime.utc(2026, 12, 2, 8),
    expiresAt: DateTime.utc(2026, 12, 2, 8, 30),
    canConfirm: true,
  );

  const others = OfficeProposal(
    id: 'req-2',
    actionKey: 'update_record',
    summary: '[AI-TEST] Move the visit to Friday',
    agentName: '[AI-TEST] Planning agent',
    taskTitle: '[AI-TEST] Weekly plan',
    needsTake: true,
  );

  const review = OfficeReviewTask(
    id: 'task-9',
    title: '[AI-TEST] Weekly summary',
    agentName: '[AI-TEST] Report agent',
    dutyTitle: '[AI-TEST] Reporting',
    resultSummary: '[AI-TEST] Twelve tickets closed, two overdue.',
    reviewRound: 1,
    checklistCount: 2,
    canReview: true,
    canSendBack: true,
  );

  const handover = OfficeHandover(
    id: 'ho-1',
    taskId: 'task-5',
    taskTitle: '[AI-TEST] Stock count',
    fromAgentName: '[AI-TEST] Agent A',
    toAgentName: '[AI-TEST] Agent B',
    reason: '[AI-TEST] Outside my products',
  );

  OfficeInbox full() => OfficeInbox(
        proposals: [mine, others],
        reviews: const [review],
        handovers: const [handover],
      );

  Future<void> pump(WidgetTester tester) async {
    // A tall surface: every card is built (the list is lazy) and tappable.
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: OfficeApprovalsInboxScreen(
        clock: () => DateTime.utc(2026, 12, 2, 8, 10),
      ),
    ));
    await tester.pumpAndSettle();
  }

  setUpAll(() {
    registerFallbackValue(mine);
    registerFallbackValue(review);
    registerFallbackValue(handover);
  });

  setUp(() async {
    await sl.reset();
    api = _MockApprovals();
    OfficeServices.override(approvals: api);
    when(() => api.isOffline).thenReturn(false);
    when(() => api.inbox()).thenAnswer((_) async => full());
    when(() => api.cachedInbox(now: any(named: 'now')))
        .thenAnswer((_) async => null);
  });

  tearDown(() async {
    OfficeServices.reset();
    await sl.reset();
  });

  group('list', () {
    testWidgets('three sections with counts; who the approver is', (tester) async {
      await pump(tester);

      expect(find.text('Office approvals'), findsOneWidget);
      expect(find.text('Proposals (2)'), findsOneWidget);
      expect(find.text('Needs review (1)'), findsOneWidget);
      expect(find.text('Hand-over proposal (1)'), findsOneWidget);

      expect(
        find.text('[AI-TEST] Maintenance agent · task: [AI-TEST] Morning round'),
        findsOneWidget,
      );
      expect(find.text('[AI-TEST] Open a ticket for the cold room door'), findsOneWidget);
      expect(find.textContaining('You are the approver.'), findsOneWidget);
      expect(find.textContaining('Valid until'), findsOneWidget);
      expect(find.textContaining('The responsible person is the approver.'), findsOneWidget);

      expect(find.text('[AI-TEST] Weekly summary'), findsOneWidget);
      expect(find.text('[AI-TEST] Twelve tickets closed, two overdue.'), findsOneWidget);
      expect(find.text('Round 1 of 3'), findsOneWidget);

      expect(
        find.text('[AI-TEST] Agent A suggests giving this task to [AI-TEST] Agent B.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('office_offline_banner')), findsNothing);
    });

    testWidgets('a narrow phone lays the cards out without overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: OfficeApprovalsInboxScreen()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Proposals (2)'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -1200));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('nothing waits → empty state, not an error', (tester) async {
      when(() => api.inbox()).thenAnswer((_) async => OfficeInbox.empty);
      await pump(tester);
      expect(find.text('Nothing waits for your decision'), findsOneWidget);
      expect(find.text('The approvals could not be loaded'), findsNothing);
    });

    testWidgets('failed load without a saved copy → failure + retry', (tester) async {
      when(() => api.inbox()).thenThrow(
          const OfficeException(OfficeErrorKind.network, 'socket closed'));
      await pump(tester);

      expect(find.text('The approvals could not be loaded'), findsOneWidget);
      expect(find.textContaining('does not mean that nothing is waiting'), findsOneWidget);
      expect(find.text('Nothing waits for your decision'), findsNothing);

      when(() => api.inbox()).thenAnswer((_) async => full());
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Proposals (2)'), findsOneWidget);
    });

    testWidgets('failed load with a saved copy → read-only list, no buttons',
        (tester) async {
      when(() => api.inbox()).thenThrow(
          const OfficeException(OfficeErrorKind.network, 'socket closed'));
      when(() => api.cachedInbox(now: any(named: 'now'))).thenAnswer(
        (_) async => OfficeCached(full(), DateTime.utc(2026, 12, 2, 7, 55)),
      );
      await pump(tester);

      expect(find.byKey(const Key('office_offline_banner')), findsOneWidget);
      expect(find.textContaining('Showing the saved list'), findsOneWidget);
      expect(find.text('[AI-TEST] Weekly summary'), findsOneWidget);
      expect(find.byKey(const Key('office_proposal_approve_req-1')), findsNothing);
      expect(find.byKey(const Key('office_review_accept_task-9')), findsNothing);
      expect(find.byKey(const Key('office_handover_approve_ho-1')), findsNothing);
    });

    testWidgets('a refusal by the server is not covered by the saved copy',
        (tester) async {
      when(() => api.inbox()).thenThrow(const OfficeException(
          OfficeErrorKind.forbidden, 'permission denied',
          code: '42501'));
      await pump(tester);

      expect(find.text('You do not have permission for this.'), findsOneWidget);
      verifyNever(() => api.cachedInbox(now: any(named: 'now')));
    });
  });

  group('proposal', () {
    testWidgets('approve asks once, then decides and reloads', (tester) async {
      when(() => api.decideProposal(any(), approve: any(named: 'approve')))
          .thenAnswer((_) async => OfficeProposalOutcome.applied);
      await pump(tester);

      await tester.tap(find.byKey(const Key('office_proposal_approve_req-1')));
      await tester.pumpAndSettle();
      expect(find.text('Action requires confirmation'), findsOneWidget);
      expect(find.text('The change is made with your own rights.'), findsOneWidget);
      verifyNever(() => api.decideProposal(any(), approve: any(named: 'approve')));

      await tester.tap(find.byKey(const Key('office_confirm_ok')));
      await tester.pumpAndSettle();

      verify(() => api.decideProposal(mine, approve: true)).called(1);
      expect(find.text('Approved and applied.'), findsOneWidget);
      verify(() => api.inbox()).called(2);
    });

    testWidgets('backing out of the question sends nothing', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('office_proposal_approve_req-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      verifyNever(() => api.decideProposal(any(), approve: any(named: 'approve')));
    });

    testWidgets('reject of a proposal that must be taken first says so',
        (tester) async {
      when(() => api.decideProposal(any(), approve: any(named: 'approve')))
          .thenAnswer((_) async => OfficeProposalOutcome.rejected);
      await pump(tester);

      await tester.tap(find.byKey(const Key('office_proposal_reject_req-2')));
      await tester.pumpAndSettle();
      expect(find.text('Reject this proposal?'), findsOneWidget);
      expect(find.text('Nothing will be written.'), findsOneWidget);
      expect(find.textContaining('first taken over by you'), findsOneWidget);

      await tester.tap(find.byKey(const Key('office_confirm_ok')));
      await tester.pumpAndSettle();
      verify(() => api.decideProposal(others, approve: false)).called(1);
      expect(find.text('Proposal rejected.'), findsOneWidget);
    });

    testWidgets('no longer waiting → the reason is said and the list is read again',
        (tester) async {
      when(() => api.decideProposal(any(), approve: any(named: 'approve')))
          .thenThrow(const OfficeException(OfficeErrorKind.proposalGone, 'expired'));
      await pump(tester);

      await tester.tap(find.byKey(const Key('office_proposal_approve_req-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('office_confirm_ok')));
      await tester.pumpAndSettle();

      expect(find.textContaining('This proposal is no longer waiting'), findsOneWidget);
      expect(find.text('Approved and applied.'), findsNothing);
      verify(() => api.inbox()).called(2);
    });

    testWidgets('offline → clear message before any question, nothing sent',
        (tester) async {
      when(() => api.isOffline).thenReturn(true);
      await pump(tester);

      await tester.tap(find.byKey(const Key('office_proposal_approve_req-1')));
      await tester.pumpAndSettle();

      expect(find.textContaining('You are offline.'), findsOneWidget);
      expect(find.text('Action requires confirmation'), findsNothing);
      verifyNever(() => api.decideProposal(any(), approve: any(named: 'approve')));
    });
  });

  group('review', () {
    testWidgets('accept names the acceptance points, then accepts', (tester) async {
      when(() => api.acceptReview(any())).thenAnswer((_) async {});
      await pump(tester);

      await tester.tap(find.byKey(const Key('office_review_accept_task-9')));
      await tester.pumpAndSettle();
      expect(find.text('Accept this result?'), findsOneWidget);
      expect(find.textContaining('This task has 2 acceptance points.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('office_confirm_ok')));
      await tester.pumpAndSettle();
      verify(() => api.acceptReview(review)).called(1);
      expect(find.text('Result accepted.'), findsOneWidget);
    });

    testWidgets('send back needs a note', (tester) async {
      when(() => api.sendBackReview(any(), any())).thenAnswer((_) async {});
      await pump(tester);

      await tester.tap(find.byKey(const Key('office_review_send_back_task-9')));
      await tester.pumpAndSettle();
      expect(find.text('What should change?'), findsOneWidget);

      await tester.tap(find.byKey(const Key('office_send_back_ok')));
      await tester.pumpAndSettle();
      expect(find.text('Write a note to send it back.'), findsOneWidget);
      verifyNever(() => api.sendBackReview(any(), any()));

      await tester.enterText(
          find.byKey(const Key('office_send_back_note')), ' [AI-TEST] add the overdue list ');
      await tester.tap(find.byKey(const Key('office_send_back_ok')));
      await tester.pumpAndSettle();

      verify(() => api.sendBackReview(review, '[AI-TEST] add the overdue list')).called(1);
      expect(find.text('The task went back to the agent.'), findsOneWidget);
    });

    testWidgets('rounds used up → no send-back button', (tester) async {
      when(() => api.inbox()).thenAnswer((_) async => const OfficeInbox(
            reviews: [
              OfficeReviewTask(
                id: 'task-9',
                title: '[AI-TEST] Weekly summary',
                reviewRound: 3,
                canReview: true,
              ),
            ],
          ));
      await pump(tester);
      expect(find.byKey(const Key('office_review_accept_task-9')), findsOneWidget);
      expect(find.byKey(const Key('office_review_send_back_task-9')), findsNothing);
    });
  });

  group('hand-over', () {
    testWidgets('approve and reject go through with the decision', (tester) async {
      when(() => api.decideHandover(any(), approve: any(named: 'approve')))
          .thenAnswer((_) async {});
      await pump(tester);

      await tester.tap(find.byKey(const Key('office_handover_approve_ho-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('office_confirm_ok')));
      await tester.pumpAndSettle();
      verify(() => api.decideHandover(handover, approve: true)).called(1);
      expect(find.text('Hand-over decision saved.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('office_handover_reject_ho-1')));
      await tester.pumpAndSettle();
      expect(find.text('Reject this hand-over?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('office_confirm_ok')));
      await tester.pumpAndSettle();
      verify(() => api.decideHandover(handover, approve: false)).called(1);
    });

    testWidgets('task busy → the reason is said', (tester) async {
      when(() => api.decideHandover(any(), approve: any(named: 'approve')))
          .thenThrow(const OfficeException(OfficeErrorKind.taskBusy, 'office_task_busy'));
      await pump(tester);

      await tester.tap(find.byKey(const Key('office_handover_approve_ho-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('office_confirm_ok')));
      await tester.pumpAndSettle();
      expect(find.textContaining('The task is running or waits for an approval'), findsOneWidget);
    });
  });

  group('texts + routes', () {
    test('the action\'s own answer is shown; an unknown failure is generic', () {
      expect(
        officeErrorText(const OfficeException(OfficeErrorKind.other, 'x',
            detail: '[AI-TEST] subject is required')),
        '[AI-TEST] subject is required',
      );
      expect(
        officeErrorText(const OfficeException(OfficeErrorKind.other, 'x')),
        'Something went wrong.',
      );
      expect(officeErrorText(StateError('x')), 'Something went wrong.');
      expect(
        officeErrorText(const OfficeException(OfficeErrorKind.offline, 'offline')),
        officeOfflineWriteMessage(),
      );
    });

    test('placeholders: the web form {{x}} and the single-brace form', () {
      expect(officeT('k', 'Valid until {{time}}', params: {'time': '09:00'}),
          'Valid until 09:00');
      expect(officeT('k', 'Round {n} of {max}', params: {'n': 2, 'max': 3}),
          'Round 2 of 3');
    });

    test('officeResolve: approvals + review open the inbox, others do not', () {
      MenuItem item(String path) =>
          MenuItem(itemKey: path, title: path, path: path);
      expect(officeResolve(item('/office/approvals')),
          isA<OfficeApprovalsInboxScreen>());
      expect(officeResolve(item('/office/review/')),
          isA<OfficeApprovalsInboxScreen>());
      expect(officeResolve(item('/office/agents')), isNull);
      expect(officeResolve(item('/office')), isNull);
      expect(officeResolve(item('/fixflow/approvals')), isNull);
    });
  });
}
