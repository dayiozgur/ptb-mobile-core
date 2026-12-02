import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/supabase_fakes.dart';

/// In-memory cache (JSON round trip, like the real CacheManager).
class _MemCache extends Mock implements CacheManager {
  final store = <String, Object?>{};

  @override
  Future<void> set<T>(String key, T value,
      {Duration ttl = const Duration(hours: 1)}) async {
    store[key] = jsonDecode(jsonEncode(value));
  }

  @override
  Future<T?> get<T>(String key) async => store[key] as T?;
}

class _BrokenCache extends _MemCache {
  @override
  Future<void> set<T>(String key, T value,
          {Duration ttl = const Duration(hours: 1)}) async =>
      throw StateError('not init');

  @override
  Future<T?> get<T>(String key) async => throw StateError('not init');
}

/// Unit tests of the office approvals inbox: repository (server contract,
/// error classes) + service (inbox, saved copy, write guard). All rows are
/// test data, marked [AI-TEST].
void main() {
  late SupabaseHarness h;
  late _MemCache cache;
  late bool offline;
  late OfficeApprovalService svc;

  const fnApprovals = OfficeApprovalRepository.fnApprovals;
  const fnTake = OfficeApprovalRepository.fnProposalTake;
  const fnState = OfficeApprovalRepository.fnWorkState;
  const fnInbox = OfficeApprovalRepository.fnReviewInbox;
  const fnReview = OfficeApprovalRepository.fnTaskReview;
  const fnHandover = OfficeApprovalRepository.fnHandoverDecide;
  const ef = OfficeApprovalRepository.confirmFunction;

  Map<String, dynamic> proposalRow({
    String id = 'req-1',
    bool mine = true,
    String created = '2026-12-02T08:00:00Z',
    String expires = '2026-12-02T08:30:00Z',
  }) =>
      {
        'id': id,
        'request_id': id,
        'action_key': 'create_ticket',
        'name': 'action_create_ticket',
        'summary': '[AI-TEST] Open a ticket for the cold room door',
        'params': {'subject': '[AI-TEST] staged content'},
        'agent_id': 'agent-1',
        'agent_name': '[AI-TEST] Maintenance agent',
        'office_task_id': 'task-1',
        'task_title': '[AI-TEST] Morning round',
        'platform_code': 'fixflow',
        'created_at': created,
        'expires_at': expires,
        'approver_id': 'placeholder-approver',
        'can_confirm': mine,
        'needs_take': !mine,
      };

  final reviewRow = {
    'id': 'task-9',
    'title': '[AI-TEST] Weekly summary',
    'agent_name': '[AI-TEST] Report agent',
    'duty_title': '[AI-TEST] Reporting',
    'result_summary': '[AI-TEST] Twelve tickets closed, two overdue.',
    'updated_at': '2026-12-02T07:00:00Z',
    'review_round': 1,
    'checklist': ['[AI-TEST] point a', '[AI-TEST] point b'],
    'can_review': true,
    'can_send_back': true,
    'reviewer_active': true,
    'status': 'waiting_review',
  };

  final handoverRow = {
    'id': 'ho-1',
    'task_id': 'task-5',
    'task_title': '[AI-TEST] Stock count',
    'from_agent_name': '[AI-TEST] Agent A',
    'to_agent_id': 'agent-2',
    'to_agent_name': '[AI-TEST] Agent B',
    'reason': '[AI-TEST] Outside my products',
    'created_at': '2026-12-02T06:00:00Z',
  };

  void stubInbox({
    List<Map<String, dynamic>>? proposals,
    bool workReady = true,
  }) {
    h.stubRpc(fnApprovals, result: proposals ?? [proposalRow()]);
    if (workReady) {
      h.stubRpc(fnState, result: {'ready': true, 'max_rounds': 3});
      h.stubRpc(fnInbox, result: {
        'reviews': [reviewRow],
        'handovers': [handoverRow],
      });
    } else {
      h.stubRpc(fnState,
          error: const PostgrestException(
              message: 'Could not find the function', code: 'PGRST202'));
    }
  }

  setUp(() {
    h = SupabaseHarness();
    cache = _MemCache();
    offline = false;
    svc = OfficeApprovalService(
      repository: OfficeApprovalRepository(supabase: h.client),
      cache: cache,
      isOffline: () => offline,
      cacheScope: () => 'tenant-x.person-x',
    );
  });

  group('inbox', () {
    test('proposals oldest first + reviews + hand-overs, flags from the server',
        () async {
      stubInbox(proposals: [
        proposalRow(id: 'req-2', mine: false, created: '2026-12-02T09:00:00Z'),
        proposalRow(id: 'req-1', created: '2026-12-02T08:00:00Z'),
      ]);
      final box = await svc.inbox();

      expect(box.proposals.map((p) => p.id), ['req-1', 'req-2']);
      final p = box.proposals.first;
      expect(p.actionKey, 'create_ticket');
      expect(p.summary, contains('cold room door'));
      expect(p.agentName, '[AI-TEST] Maintenance agent');
      expect(p.taskTitle, '[AI-TEST] Morning round');
      expect(p.canConfirm, isTrue);
      expect(p.needsTake, isFalse);
      expect(p.expiresAt, DateTime.utc(2026, 12, 2, 8, 30));
      expect(box.proposals.last.needsTake, isTrue);

      final r = box.reviews.single;
      expect(r.title, '[AI-TEST] Weekly summary');
      expect(r.reviewRound, 1);
      expect(r.checklistCount, 2);
      expect(r.canReview, isTrue);
      expect(r.canSendBack, isTrue);

      final ho = box.handovers.single;
      expect(ho.fromAgentName, '[AI-TEST] Agent A');
      expect(ho.toAgentName, '[AI-TEST] Agent B');

      expect(box.workReady, isTrue);
      expect(box.maxRounds, 3);
      expect(box.total, 4);
    });

    test('work functions missing → proposals only, review inbox not asked',
        () async {
      stubInbox(workReady: false);
      final box = await svc.inbox();
      expect(box.proposals, hasLength(1));
      expect(box.reviews, isEmpty);
      expect(box.handovers, isEmpty);
      expect(box.workReady, isFalse);
      verifyNever(() => h.client.rpc<dynamic>(fnInbox));
    });

    test('refused proposals read → forbidden, never an empty inbox', () async {
      stubInbox();
      h.stubRpc(fnApprovals,
          error: const PostgrestException(
              message: 'permission denied', code: '42501'));
      await expectLater(
        svc.inbox(),
        throwsA(isA<OfficeException>()
            .having((e) => e.kind, 'kind', OfficeErrorKind.forbidden)),
      );
      expect(cache.store, isEmpty);
    });

    test('failed review inbox → the whole load fails', () async {
      stubInbox();
      h.stubRpc(fnInbox, error: Exception('connection closed'));
      await expectLater(
        svc.inbox(),
        throwsA(isA<OfficeException>()
            .having((e) => e.kind, 'kind', OfficeErrorKind.network)),
      );
    });

    test('product switched off is told apart by the message', () async {
      stubInbox();
      h.stubRpc(fnApprovals,
          error: const PostgrestException(
              message: 'office_disabled', code: '55000'));
      await expectLater(
        svc.inbox(),
        throwsA(isA<OfficeException>()
            .having((e) => e.kind, 'kind', OfficeErrorKind.productOff)),
      );
    });
  });

  group('saved copy', () {
    test('holds what the cards show — no staged params, no approver id',
        () async {
      stubInbox();
      await svc.inbox();

      final raw = jsonEncode(cache.store['office.inbox.tenant-x.person-x']);
      expect(raw, isNot(contains('staged content')));
      expect(raw, isNot(contains('params')));
      expect(raw, isNot(contains('approver_id')));

      final hit = await svc.cachedInbox(now: DateTime.utc(2026, 12, 2, 8, 10));
      expect(hit, isNotNull);
      expect(hit!.value.proposals.single.id, 'req-1');
      expect(hit.value.reviews.single.checklistCount, 2);
      expect(hit.value.handovers.single.id, 'ho-1');
      expect(hit.value.maxRounds, 3);
    });

    test('a proposal whose time has run out is left out', () async {
      stubInbox();
      await svc.inbox();
      final hit = await svc.cachedInbox(now: DateTime.utc(2026, 12, 2, 9));
      expect(hit!.value.proposals, isEmpty);
      expect(hit.value.reviews, hasLength(1));
    });

    test('nothing saved → null; a broken cache never breaks a load', () async {
      expect(await svc.cachedInbox(), isNull);

      final broken = OfficeApprovalService(
        repository: OfficeApprovalRepository(supabase: h.client),
        cache: _BrokenCache(),
        isOffline: () => false,
        cacheScope: () => 'tenant-x.person-x',
      );
      stubInbox();
      expect((await broken.inbox()).proposals, hasLength(1));
      expect(await broken.cachedInbox(), isNull);
    });

    test('a decided row leaves the saved copy', () async {
      stubInbox();
      final box = await svc.inbox();
      h.stubFunction(ef, data: {'ok': true, 'request_id': 'req-1'});
      await svc.decideProposal(box.proposals.single, approve: true);

      final hit = await svc.cachedInbox(now: DateTime.utc(2026, 12, 2, 8, 10));
      expect(hit!.value.proposals, isEmpty);
      expect(hit.value.reviews, hasLength(1));
    });
  });

  group('decideProposal', () {
    final mine = OfficeProposal.fromJson(proposalRow());
    final others = OfficeProposal.fromJson(proposalRow(id: 'req-2', mine: false));

    test('designated approver: confirm call only, with id + decision',
        () async {
      h.stubFunction(ef, data: {
        'ok': true,
        'request_id': 'req-1',
        'action_key': 'create_ticket',
        'result': {'id': 'new-1'},
      });
      final out = await svc.decideProposal(mine, approve: true);
      expect(out, OfficeProposalOutcome.applied);
      expect(h.capturedFunctionBody(ef), {
        'mode': 'confirm_action',
        'request_id': 'req-1',
        'decision': 'confirm',
      });
      verifyNever(
          () => h.client.rpc<dynamic>(fnTake, params: any(named: 'params')));
    });

    test('not the approver yet: take first, then reject = cancel', () async {
      h.stubRpc(fnTake, result: true);
      h.stubFunction(ef,
          data: {'ok': true, 'request_id': 'req-2', 'status': 'cancelled'});
      final out = await svc.decideProposal(others, approve: false);
      expect(out, OfficeProposalOutcome.rejected);
      verifyInOrder([
        () => h.client.rpc<dynamic>(fnTake, params: {'p_request': 'req-2'}),
        () => h.functions.invoke(ef, body: {
              'mode': 'confirm_action',
              'request_id': 'req-2',
              'decision': 'cancel',
            }),
      ]);
    });

    test('take refused because it no longer waits → no confirm call',
        () async {
      h.stubRpc(fnTake,
          error: const PostgrestException(
              message: 'office_proposal_not_pending', code: '55000'));
      await expectLater(
        svc.decideProposal(others, approve: true),
        throwsA(isA<OfficeException>()
            .having((e) => e.kind, 'kind', OfficeErrorKind.proposalGone)),
      );
      verifyNever(() => h.functions.invoke(ef, body: any(named: 'body')));
    });

    test('expired / already decided → proposalGone', () async {
      for (final err in ['expired', 'not_pending', 'not_found']) {
        h.stubFunction(ef, data: {'ok': false, 'error': err});
        await expectLater(
          svc.decideProposal(mine, approve: true),
          throwsA(isA<OfficeException>()
              .having((e) => e.kind, 'kind', OfficeErrorKind.proposalGone)),
          reason: err,
        );
      }
    });

    test('the action answered with its own text → shown as detail', () async {
      h.stubFunction(ef,
          data: {'ok': false, 'error': '[AI-TEST] subject is required'});
      await expectLater(
        svc.decideProposal(mine, approve: true),
        throwsA(isA<OfficeException>()
            .having((e) => e.kind, 'kind', OfficeErrorKind.other)
            .having((e) => e.detail, 'detail', '[AI-TEST] subject is required')),
      );
    });

    test('licence ended (402) and refused sign-in (401) are told apart',
        () async {
      h.stubFunction(ef,
          error: const FunctionException(
              status: 402,
              details: {'error': 'license', 'code': 'ERR_ENTITLEMENT'}));
      await expectLater(
        svc.decideProposal(mine, approve: true),
        throwsA(isA<OfficeException>()
            .having((e) => e.kind, 'kind', OfficeErrorKind.license)),
      );

      h.stubFunction(ef,
          error: const FunctionException(
              status: 401, details: {'error': 'authentication required'}));
      await expectLater(
        svc.decideProposal(mine, approve: true),
        throwsA(isA<OfficeException>()
            .having((e) => e.kind, 'kind', OfficeErrorKind.forbidden)),
      );
    });

    test('502 = the action failed in the database: its message is the detail',
        () async {
      h.stubFunction(ef,
          error: const FunctionException(
              status: 502, details: {'error': '[AI-TEST] row not allowed'}));
      await expectLater(
        svc.decideProposal(mine, approve: true),
        throwsA(isA<OfficeException>()
            .having((e) => e.kind, 'kind', OfficeErrorKind.other)
            .having((e) => e.detail, 'detail', '[AI-TEST] row not allowed')),
      );
    });

    test('no answer from the server → network', () async {
      h.stubFunction(ef, error: Exception('socket closed'));
      await expectLater(
        svc.decideProposal(mine, approve: true),
        throwsA(isA<OfficeException>()
            .having((e) => e.kind, 'kind', OfficeErrorKind.network)),
      );
    });
  });

  group('review + hand-over', () {
    final task = OfficeReviewTask.fromJson(reviewRow);
    final handover = OfficeHandover.fromJson(handoverRow);

    test('accept sends the decision without points', () async {
      h.stubRpc(fnReview, result: 'done');
      await svc.acceptReview(task);
      expect(h.capturedRpcParams(fnReview), {
        'p_task': 'task-9',
        'p_decision': 'accept',
        'p_note': null,
        'p_points': null,
      });
    });

    test('send back needs a note; the note is trimmed', () async {
      await expectLater(
        svc.sendBackReview(task, '   '),
        throwsA(isA<OfficeException>()
            .having((e) => e.kind, 'kind', OfficeErrorKind.reviewNote)),
      );
      verifyNever(
          () => h.client.rpc<dynamic>(fnReview, params: any(named: 'params')));

      h.stubRpc(fnReview, result: 'queued');
      await svc.sendBackReview(task, '  [AI-TEST] add the overdue list  ');
      expect(h.capturedRpcParams(fnReview), {
        'p_task': 'task-9',
        'p_decision': 'send_back',
        'p_note': '[AI-TEST] add the overdue list',
        'p_points': null,
      });
    });

    test('server refusals keep their class', () async {
      final cases = {
        'office_review_rounds': OfficeErrorKind.reviewRounds,
        'office_task_not_in_review': OfficeErrorKind.notInReview,
        'office_review_note': OfficeErrorKind.reviewNote,
      };
      for (final c in cases.entries) {
        h.stubRpc(fnReview,
            error: PostgrestException(message: c.key, code: '55000'));
        await expectLater(
          svc.sendBackReview(task, '[AI-TEST] note'),
          throwsA(isA<OfficeException>()
              .having((e) => e.kind, 'kind', c.value)),
          reason: c.key,
        );
      }
    });

    test('hand-over: approve / reject with the row id', () async {
      h.stubRpc(fnHandover, result: 'task-new');
      await svc.decideHandover(handover, approve: true);
      expect(h.capturedRpcParams(fnHandover),
          {'p_handover': 'ho-1', 'p_approve': true});

      await svc.decideHandover(handover, approve: false);
      expect(h.capturedRpcParams(fnHandover),
          {'p_handover': 'ho-1', 'p_approve': false});
    });

    test('hand-over refusals keep their class', () async {
      final cases = {
        'office_task_busy': OfficeErrorKind.taskBusy,
        'office_handover_not_pending': OfficeErrorKind.handoverGone,
      };
      for (final c in cases.entries) {
        h.stubRpc(fnHandover,
            error: PostgrestException(message: c.key, code: '55000'));
        await expectLater(
          svc.decideHandover(handover, approve: true),
          throwsA(isA<OfficeException>()
              .having((e) => e.kind, 'kind', c.value)),
          reason: c.key,
        );
      }
    });
  });

  group('offline write guard', () {
    test('no decision leaves the device while offline', () async {
      offline = true;
      final p = OfficeProposal.fromJson(proposalRow(mine: false));
      final t = OfficeReviewTask.fromJson(reviewRow);
      final ho = OfficeHandover.fromJson(handoverRow);
      final offlineError = throwsA(isA<OfficeException>()
          .having((e) => e.kind, 'kind', OfficeErrorKind.offline));

      await expectLater(svc.decideProposal(p, approve: true), offlineError);
      await expectLater(svc.decideProposal(p, approve: false), offlineError);
      await expectLater(svc.acceptReview(t), offlineError);
      await expectLater(svc.sendBackReview(t, '[AI-TEST] note'), offlineError);
      await expectLater(svc.decideHandover(ho, approve: true), offlineError);

      verifyNever(() => h.client.rpc<dynamic>(any(), params: any(named: 'params')));
      verifyNever(() => h.functions.invoke(any(), body: any(named: 'body')));
    });
  });

  group('models', () {
    test('missing keys never crash; action key falls back to the name', () {
      final p = OfficeProposal.fromJson({
        'request_id': 'req-7',
        'name': 'action_send_mail_draft',
      });
      expect(p.id, 'req-7');
      expect(p.actionKey, 'send_mail_draft');
      expect(p.summary, '');
      expect(p.canConfirm, isFalse);
      expect(p.isExpiredAt(DateTime.utc(2030)), isFalse);

      final t = OfficeReviewTask.fromJson({'id': 'task-1'});
      expect(t.canReview, isFalse);
      expect(t.reviewerActive, isNull);
      expect(t.checklistCount, 0);

      expect(OfficeInbox.fromCacheJson(const {}).isEmpty, isTrue);
    });

    test('error classes: message first, then the code', () {
      expect(officeErrorFromPostgrest('office_agents_disabled', '55000').kind,
          OfficeErrorKind.agentsOff);
      expect(officeErrorFromPostgrest('no function', '42883').kind,
          OfficeErrorKind.notReady);
      expect(officeErrorFromPostgrest('x', 'PGRST116').kind,
          OfficeErrorKind.notFound);
      expect(officeErrorFromPostgrest('x', null).kind, OfficeErrorKind.other);
    });
  });
}
