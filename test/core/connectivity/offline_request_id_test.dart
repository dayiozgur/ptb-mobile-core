import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/supabase_fakes.dart';

class _MockTenantService extends Mock implements TenantService {}

class _MockCache extends Mock implements CacheManager {}

/// A queued write is sent under ONE id on every attempt, so the server
/// applies it once (an attempt whose answer was lost must not be stored
/// again):
///  * comment → the id is the row's `id`; a second send hits the primary key;
///  * work log → `fn_ppm_log_work(…, p_client_request_id)` (platform proposal
///    `*_ppm_log_work_client_request_id.sql`), with a fallback while the
///    server does not know the parameter;
///  * status change → `clientRequestId` in the `status-transition` request.
void main() {
  const requestUuid = '6f1c2a9e-4b7d-4c1a-9e55-0a1b2c3d4e5f';
  final createdAt = DateTime.parse('2026-12-03T09:00:00.000');

  group('PendingOperation.clientRequestId', () {
    PendingOperation op(String? idempotencyKey) => PendingOperation.rpc(
          id: 'op-1',
          function: 'fn_x',
          createdAt: createdAt,
          idempotencyKey: idempotencyKey,
        );

    test('a uuid key is the request id (lower case)', () {
      expect(op(requestUuid).clientRequestId, requestUuid);
      expect(op(requestUuid.toUpperCase()).clientRequestId, requestUuid);
    });

    test('no key, or a key that is not a uuid → null', () {
      expect(op(null).clientRequestId, isNull);
      expect(op('').clientRequestId, isNull);
      expect(op('leave-2026-12-03').clientRequestId, isNull);
      expect(op('$requestUuid-x').clientRequestId, isNull);
    });

    test('the id survives the stored form (a restart sends the same id)', () {
      final restored = PendingOperation.fromJson(op(requestUuid).toJson());
      expect(restored.clientRequestId, requestUuid);
    });
  });

  group('work log replay (fn_ppm_log_work)', () {
    late SupabaseHarness h;
    late SupabaseReplayDispatcher dispatcher;

    setUp(() {
      h = SupabaseHarness();
      dispatcher = SupabaseReplayDispatcher(h.client);
    });

    PendingOperation logWork({
      String? idempotencyKey = requestUuid,
      Map<String, dynamic>? params,
    }) =>
        PendingOperation.rpc(
          id: 'op-1',
          function: 'fn_ppm_log_work',
          params: params ?? {'p_submission_id': 's1', 'p_hours_spent': 2.5},
          createdAt: createdAt,
          idempotencyKey: idempotencyKey,
        );

    test('the queue key is sent as p_client_request_id', () async {
      h.stubRpc('fn_ppm_log_work', result: requestUuid);

      expect(await dispatcher.dispatch(logWork()), isTrue);

      expect(h.capturedRpcParams('fn_ppm_log_work'), {
        'p_submission_id': 's1',
        'p_hours_spent': 2.5,
        'p_client_request_id': requestUuid,
      });
    });

    test('every attempt sends the SAME id', () async {
      h.stubRpc('fn_ppm_log_work', result: requestUuid);
      final op = logWork();

      await dispatcher.dispatch(op);
      await dispatcher.dispatch(PendingOperation.fromJson(op.toJson()));

      final sent = verify(() => h.client.rpc<dynamic>('fn_ppm_log_work',
          params: captureAny(named: 'params'))).captured;
      expect(sent, hasLength(2));
      expect(
        sent.map((p) => (p as Map)['p_client_request_id']).toSet(),
        {requestUuid},
      );
    });

    test('a key that is not a uuid is not sent (the server takes a uuid)',
        () async {
      h.stubRpc('fn_ppm_log_work', result: null);

      await dispatcher.dispatch(logWork(idempotencyKey: 'not-a-uuid'));

      expect(
        h.capturedRpcParams('fn_ppm_log_work')!
            .containsKey('p_client_request_id'),
        isFalse,
      );
    });

    test('an id the caller already put in the parameters is kept', () async {
      h.stubRpc('fn_ppm_log_work', result: null);
      const own = '11111111-1111-4111-8111-111111111111';

      await dispatcher.dispatch(logWork(params: {
        'p_submission_id': 's1',
        'p_hours_spent': 1,
        'p_client_request_id': own,
      }));

      expect(
        h.capturedRpcParams('fn_ppm_log_work')!['p_client_request_id'],
        own,
      );
    });

    test('a function that takes no request id gets none', () async {
      h.stubRpc('fn_crm_complete_activity', result: null);
      final op = PendingOperation.rpc(
        id: 'op-2',
        function: 'fn_crm_complete_activity',
        params: {'p_activity_id': 'a1'},
        createdAt: createdAt,
        idempotencyKey: requestUuid,
      );

      await dispatcher.dispatch(op);

      expect(h.capturedRpcParams('fn_crm_complete_activity'),
          {'p_activity_id': 'a1'});
    });

    test(
        'server without the parameter yet (PGRST202) → sent once more without '
        'it; the write goes through', () async {
      final withId = <Map<String, dynamic>>[];
      final withoutId = <Map<String, dynamic>>[];
      when(() => h.client.rpc<dynamic>('fn_ppm_log_work',
          params: any(named: 'params'))).thenAnswer((invocation) {
        final params = Map<String, dynamic>.from(
            invocation.namedArguments[#params] as Map);
        if (params.containsKey('p_client_request_id')) {
          withId.add(params);
          return FakeFilterBuilder<dynamic>(
            error: const PostgrestException(
              message: 'Could not find the function public.fn_ppm_log_work',
              code: 'PGRST202',
            ),
          );
        }
        withoutId.add(params);
        return FakeFilterBuilder<dynamic>(result: 'new-id');
      });

      expect(await dispatcher.dispatch(logWork()), isTrue);

      expect(withId, hasLength(1));
      expect(withoutId, [
        {'p_submission_id': 's1', 'p_hours_spent': 2.5},
      ]);
    });

    test('any other error is thrown as before — no second call', () async {
      var calls = 0;
      when(() => h.client.rpc<dynamic>('fn_ppm_log_work',
          params: any(named: 'params'))).thenAnswer((_) {
        calls++;
        return FakeFilterBuilder<dynamic>(
          error: const PostgrestException(message: 'timeout', code: '57014'),
        );
      });

      await expectLater(
        dispatcher.dispatch(logWork()),
        throwsA(isA<PostgrestException>().having((e) => e.code, 'code', '57014')),
      );
      expect(calls, 1);
    });

    test(
        'client_request_id_conflict (23505) → refused for good with a reason, '
        'no second call (not retried three times)', () async {
      var calls = 0;
      when(() => h.client.rpc<dynamic>('fn_ppm_log_work',
          params: any(named: 'params'))).thenAnswer((_) {
        calls++;
        return FakeFilterBuilder<dynamic>(
          error: const PostgrestException(
            message: 'client_request_id_conflict',
            code: '23505',
          ),
        );
      });

      await expectLater(
        dispatcher.dispatch(logWork()),
        throwsA(isA<OfflineWriteRejected>()
            .having((e) => e.reason, 'reason', OperationRejection.conflict)
            .having((e) => e.messageKey, 'key', 'offline.rejected.duplicate')),
      );
      expect(calls, 1);
    });
  });

  group('CRM activity replay (fn_crm_log_activity)', () {
    late SupabaseHarness h;
    late SupabaseReplayDispatcher dispatcher;

    setUp(() {
      h = SupabaseHarness();
      dispatcher = SupabaseReplayDispatcher(h.client);
    });

    PendingOperation logActivity() => PendingOperation.rpc(
          id: 'op-3',
          function: 'fn_crm_log_activity',
          params: {'p_subject': 'call', 'p_activity_type': 'call'},
          createdAt: createdAt,
          idempotencyKey: requestUuid,
        );

    test('the queue key is sent as p_client_request_id on every attempt',
        () async {
      h.stubRpc('fn_crm_log_activity', result: 'act-1');
      final op = logActivity();

      expect(await dispatcher.dispatch(op), isTrue);
      expect(await dispatcher.dispatch(PendingOperation.fromJson(op.toJson())),
          isTrue);

      final sent = verify(() => h.client.rpc<dynamic>('fn_crm_log_activity',
          params: captureAny(named: 'params'))).captured;
      expect(sent, hasLength(2));
      for (final p in sent) {
        expect(p, {
          'p_subject': 'call',
          'p_activity_type': 'call',
          'p_client_request_id': requestUuid,
        });
      }
    });

    test('server without the parameter yet (PGRST202) → once more without it',
        () async {
      var withId = 0;
      final without = <Map<String, dynamic>>[];
      when(() => h.client.rpc<dynamic>('fn_crm_log_activity',
          params: any(named: 'params'))).thenAnswer((invocation) {
        final params = Map<String, dynamic>.from(
            invocation.namedArguments[#params] as Map);
        if (params.containsKey('p_client_request_id')) {
          withId++;
          return FakeFilterBuilder<dynamic>(
            error: const PostgrestException(
              message: 'Could not find the function',
              code: 'PGRST202',
            ),
          );
        }
        without.add(params);
        return FakeFilterBuilder<dynamic>(result: 'act-1');
      });

      expect(await dispatcher.dispatch(logActivity()), isTrue);

      expect(withId, 1);
      expect(without, [
        {'p_subject': 'call', 'p_activity_type': 'call'},
      ]);
    });

    test(
        'client_request_id_conflict (23505) → refused for good, notice '
        'offline.rejected.duplicate, no second call', () async {
      var calls = 0;
      when(() => h.client.rpc<dynamic>('fn_crm_log_activity',
          params: any(named: 'params'))).thenAnswer((_) {
        calls++;
        return FakeFilterBuilder<dynamic>(
          error: const PostgrestException(
            message: 'client_request_id_conflict',
            code: '23505',
          ),
        );
      });

      await expectLater(
        dispatcher.dispatch(logActivity()),
        throwsA(isA<OfflineWriteRejected>()
            .having((e) => e.reason, 'reason', OperationRejection.conflict)
            .having((e) => e.messageKey, 'key', 'offline.rejected.duplicate')),
      );
      expect(calls, 1);
    });
  });

  group('form submit replay (form-submit)', () {
    late SupabaseHarness h;
    late EntityDataService service;

    setUp(() {
      h = SupabaseHarness();
      service = EntityDataService(supabase: h.client, cacheManager: _MockCache());
    });

    PendingOperation queued({String? idempotencyKey = requestUuid}) => PendingOperation(
          id: 'op-4',
          type: PendingOperationType.create,
          entityType: kEntitySubmitOpType,
          data: const {
            'templateId': 'tpl-1',
            'values': {'a': 1},
            'entityType': 'lead',
            'entityId': null,
            'submissionId': null,
            'asDraft': false,
          },
          createdAt: createdAt,
          idempotencyKey: idempotencyKey,
        );

    FunctionException refusal(int status, String code) => FunctionException(
          status: status,
          details: {
            'success': false,
            'error': {'code': code, 'message': code},
          },
        );

    test('the request carries clientRequestId — the same on every attempt',
        () async {
      h.stubFunction('form-submit', data: {
        'success': true,
        'data': {'id': 'r1'},
      });
      final op = queued();

      expect(await service.replaySubmit(op), isTrue);
      expect(await service.replaySubmit(PendingOperation.fromJson(op.toJson())),
          isTrue);

      final bodies = verify(() => h.functions
          .invoke('form-submit', body: captureAny(named: 'body'))).captured;
      expect(bodies, hasLength(2));
      expect(bodies.map((b) => (b as Map)['clientRequestId']).toSet(), {requestUuid});
    });

    test('a record queued by an older build sends no id', () async {
      h.stubFunction('form-submit', data: {'success': true, 'data': {}});

      await service.replaySubmit(queued(idempotencyKey: null));

      // the queue always adds a uuid key to a new write; a stored one without
      // a uuid (older build / foreign key) is the case covered here
      expect(
        h.capturedFunctionBody('form-submit')!.containsKey('clientRequestId'),
        isFalse,
      );
    });

    test('the server recognises the repeat (200, deduplicated) → done',
        () async {
      h.stubFunction('form-submit', data: {
        'success': true,
        'deduplicated': true,
        'data': {'id': 'r1'},
      });

      expect(await service.replaySubmit(queued()), isTrue);
    });

    test('409 ERR_CONFLICT → refused for good, notice offline.rejected.duplicate',
        () async {
      h.stubFunction('form-submit', error: refusal(409, 'ERR_CONFLICT'));

      await expectLater(
        service.replaySubmit(queued()),
        throwsA(isA<OfflineWriteRejected>()
            .having((e) => e.reason, 'reason', OperationRejection.conflict)
            .having((e) => e.messageKey, 'key', 'offline.rejected.duplicate')),
      );
    });

    test('409 ERR_REQUEST_IN_PROGRESS → thrown as is: retried later, not final',
        () async {
      h.stubFunction('form-submit',
          error: refusal(409, 'ERR_REQUEST_IN_PROGRESS'));

      await expectLater(
        service.replaySubmit(queued()),
        throwsA(isA<FunctionException>()),
      );
    });

    test('a 500 is thrown as before (retried later)', () async {
      h.stubFunction('form-submit', error: refusal(500, 'ERR_INTERNAL'));

      await expectLater(
        service.replaySubmit(queued()),
        throwsA(isA<FunctionException>()),
      );
    });
  });

  group('comment replay (comments.id = request id)', () {
    late SupabaseHarness h;
    late CommentsService service;

    setUp(() {
      h = SupabaseHarness();
      h.stubCurrentUser(id: 'u1');
      final tenant = _MockTenantService();
      when(() => tenant.currentTenantId).thenReturn('tenant-1');
      GetIt.instance.registerSingleton<TenantService>(tenant);
      service = CommentsService(supabase: h.client);
    });

    tearDown(() => GetIt.instance.reset());

    PendingOperation queued({String? idempotencyKey = requestUuid}) => PendingOperation(
          id: 'op-1',
          type: PendingOperationType.create,
          entityType: kCommentCreateOpType,
          entityId: 'd1',
          data: const {
            'entityType': 'deal',
            'entityId': 'd1',
            'content': 'on my way',
          },
          createdAt: createdAt,
          idempotencyKey: idempotencyKey,
        );

    Map<String, dynamic> insertedRow() {
      final insert = h.queryByTable['comments']!.calls
          .firstWhere((c) => c.memberName == #insert);
      return Map<String, dynamic>.from(insert.positionalArguments.first as Map);
    }

    test('the row is inserted under the request id', () async {
      h.stubFrom('comments', result: <String, dynamic>{
        'id': requestUuid,
        'content': 'on my way',
        'created_by': 'u1',
        'created_at': '2026-12-03T09:01:00Z',
      });

      expect(await service.replayAddComment(queued()), isTrue);

      final row = insertedRow();
      expect(row['id'], requestUuid);
      // Written then, not at the time of sending; equal = not "edited".
      final written = createdAt.toUtc().toIso8601String();
      expect((row['created_at'], row['updated_at']), (written, written));
      expect(row['content'], 'on my way');
      expect(row['entity_type'], 'deal');
      expect(row['entity_id'], 'd1');
      expect(row['tenant_id'], 'tenant-1');
      expect(row['created_by'], 'u1');
    });

    test(
        'the id is already there (23505: an earlier attempt was stored, its '
        'answer lost) → done, not an error', () async {
      h.stubFrom(
        'comments',
        error: const PostgrestException(
          message:
              'duplicate key value violates unique constraint "comment_pkey"',
          code: '23505',
        ),
      );

      expect(await service.replayAddComment(queued()), isTrue);
    });

    // Until 2026-12-26 it answered "failed": three attempts later the comment
    // was given up without its text. The queue tells the person now.
    test('a refusal is thrown as it is, for the queue to tell', () async {
      h.stubFrom(
        'comments',
        error: const PostgrestException(
          message: 'new row violates row-level security policy',
          code: '42501',
        ),
      );

      await expectLater(service.replayAddComment(queued()),
          throwsA(isA<PostgrestException>()));
    });

    test(
        'a record queued by an older build (no uuid key): inserted without an '
        'id, and a 23505 is not mistaken for "already stored"', () async {
      h.stubFrom('comments', result: <String, dynamic>{
        'id': 'server-made',
        'content': 'on my way',
        'created_by': 'u1',
        'created_at': '2026-12-03T09:01:00Z',
      });
      expect(await service.replayAddComment(queued(idempotencyKey: null)),
          isTrue);
      expect(insertedRow().containsKey('id'), isFalse);

      h.stubFrom(
        'comments',
        error: const PostgrestException(message: 'duplicate', code: '23505'),
      );
      await expectLater(
          service.replayAddComment(queued(idempotencyKey: null)),
          throwsA(isA<OfflineWriteRejected>()));
    });

    test('an online add chooses the id too: a lost answer is no second copy',
        () async {
      h.stubFrom('comments', result: const <dynamic>[]);

      final c = await service.add('deal', 'd1', 'hello');

      final row = insertedRow();
      expect(row['id'], c!.id);
      expect(row['created_at'], c.createdAt!.toUtc().toIso8601String());
      expect(row['updated_at'], row['created_at']); // not "edited" on the web
    });

    test('a comment is stored with the time it was written', () async {
      h.stubFrom('comments', result: const <dynamic>[]);
      await service.replayAddComment(queued());
      expect(insertedRow()['created_at'], createdAt.toUtc().toIso8601String());
    });
  });

  group('status change replay (status-transition)', () {
    late SupabaseHarness h;
    late FixflowStatusService service;

    setUp(() {
      h = SupabaseHarness();
      service = FixflowStatusService(
        supabase: h.client,
        session: FixflowSession.fixed(
          userId: 'u1',
          tenantId: 't1',
          roles: {'technician'},
        ),
        currentStatus: (_, __) async => 'resolved',
      );
    });

    PendingOperation queued({String? idempotencyKey = requestUuid}) => PendingOperation(
          id: 'op-1',
          type: PendingOperationType.update,
          entityType: FixflowStatusService.transitionOpType,
          entityId: 'tk-1',
          data: const {
            'entityType': 'ticket',
            'entityId': 'tk-1',
            'fromStatus': 'open',
            'toStatus': 'in_progress',
            'label': 'TK-1',
          },
          createdAt: createdAt,
          idempotencyKey: idempotencyKey,
        );

    test('the request carries its id and the status it was decided on',
        () async {
      h.stubFunction('status-transition', data: {'success': true});

      expect(await service.replayTransition(queued()), isTrue);

      expect(h.capturedFunctionBody('status-transition'), {
        'entityType': 'ticket',
        'entityId': 'tk-1',
        'toStatus': 'in_progress',
        'expectedStatus': 'open',
        'clientRequestId': requestUuid,
      });
    });

    test(
        'a repeated send the server recognises (replayed) is done — also '
        'when the record has moved on since', () async {
      // The record is "resolved" by now (see currentStatus above): without the
      // id this request would end as "changed by someone else".
      h.stubFunction('status-transition', data: {
        'success': true,
        'data': {
          'entityId': 'tk-1',
          'previousStatus': 'open',
          'newStatus': 'in_progress',
          'replayed': true,
        },
      });

      expect(await service.replayTransition(queued()), isTrue);
    });

    test('a record queued by an older build sends no id', () async {
      h.stubFunction('status-transition', data: {'success': true});

      await service.replayTransition(queued(idempotencyKey: null));

      expect(
        h.capturedFunctionBody('status-transition')!
            .containsKey('clientRequestId'),
        isFalse,
      );
    });

    test('a direct online change sends no id (nothing is repeated)', () async {
      h.stubFunction('status-transition', data: {'success': true});

      await service.executeTransition(
        entityType: 'ticket',
        entityId: 'tk-1',
        toStatus: 'in_progress',
      );

      expect(h.capturedFunctionBody('status-transition'), {
        'entityType': 'ticket',
        'entityId': 'tk-1',
        'toStatus': 'in_progress',
      });
    });
  });
}
