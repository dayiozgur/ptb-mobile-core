import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/supabase_fakes.dart';

class _MockTenantService extends Mock implements TenantService {}

/// "The client names the row": every queued insert is sent with the write's
/// request id as the row `id`. A second send hitting the primary key counts as
/// done; a unique violation on any other constraint is refused for good (no
/// three attempts, no "gave up").
void main() {
  const requestUuid = '6f1c2a9e-4b7d-4c1a-9e55-0a1b2c3d4e5f';
  final createdAt = DateTime.parse('2026-12-03T09:00:00.000');

  PostgrestException pkHit(String constraint) => PostgrestException(
        message: 'duplicate key value violates unique constraint "$constraint"',
        details: 'Key (id)=($requestUuid) already exists.',
        code: '23505',
      );
  PostgrestException otherHit(String constraint) => PostgrestException(
        message: 'duplicate key value violates unique constraint "$constraint"',
        details: 'Key (tenant_id, code)=(t, WR-1) already exists.',
        code: '23505',
      );

  group('ClientRowId helpers', () {
    PendingOperation op(String? k) => PendingOperation.tableInsert(
          id: 'op-1',
          table: 't',
          row: const {'a': 1},
          createdAt: createdAt,
          idempotencyKey: k,
        );

    test('withId: sets the id; keeps a caller-chosen id; no uuid key → as is',
        () {
      expect(ClientRowId.withId({'a': 1}, op(requestUuid)), {'a': 1, 'id': requestUuid});
      expect(ClientRowId.withId({'id': 'own', 'a': 1}, op(requestUuid)),
          {'id': 'own', 'a': 1});
      expect(ClientRowId.withId({'a': 1}, op('nope')), {'a': 1});
      expect(ClientRowId.withId({'a': 1}, op(null)), {'a': 1});
    });

    test('primary key detection: constraint name or "Key (id)="', () {
      expect(ClientRowId.isPrimaryKeyViolation(pkHit('leave_requests_pkey')),
          isTrue);
      expect(
          ClientRowId.isPrimaryKeyViolation(const PostgrestException(
              message: 'duplicate key value',
              details: 'Key (id)=(x) already exists.',
              code: '23505')),
          isTrue);
      expect(ClientRowId.isPrimaryKeyViolation(otherHit('uq_work_requests_tenant_code')),
          isFalse);
      expect(
          ClientRowId.isPrimaryKeyViolation(
              const PostgrestException(message: 'x_pkey', code: '42501')),
          isFalse);
    });

    test('insertOnce: stored now → true; primary key → false; other → rethrown',
        () async {
      expect(await ClientRowId.insertOnce(() async {}), isTrue);
      expect(
          await ClientRowId.insertOnce(() async => throw pkHit('comment_pkey')),
          isFalse);
      await expectLater(
        ClientRowId.insertOnce(() async =>
            throw const PostgrestException(message: 'timeout', code: '57014')),
        throwsA(isA<PostgrestException>()),
      );
      await expectLater(
        ClientRowId.insertOnce(() async => throw StateError('offline')),
        throwsA(isA<StateError>()),
      );
    });

    test('insertOnce: another unique constraint → refused for good, with reason',
        () async {
      await expectLater(
        ClientRowId.insertOnce(
            () async => throw otherHit('uq_work_requests_tenant_code')),
        throwsA(isA<OfflineWriteRejected>()
            .having((e) => e.reason, 'reason', OperationRejection.conflict)
            .having((e) => e.messageKey, 'key', 'offline.rejected.duplicate')),
      );
    });
  });

  group('dispatcher: table inserts are sent under the request id', () {
    late SupabaseHarness h;
    late SupabaseReplayDispatcher dispatcher;

    setUp(() {
      h = SupabaseHarness();
      dispatcher = SupabaseReplayDispatcher(h.client);
    });

    PendingOperation insertOp(String table,
            {String? idempotencyKey = requestUuid, Map<String, dynamic>? row}) =>
        PendingOperation.tableInsert(
          id: 'op-1',
          table: table,
          row: row ?? {'tenant_id': 't1', 'title': 'x'},
          createdAt: createdAt,
          idempotencyKey: idempotencyKey,
        );

    Map<String, dynamic> sentRow(String table) {
      final insert = h.queryByTable[table]!.calls
          .firstWhere((c) => c.memberName == #insert);
      return Map<String, dynamic>.from(insert.positionalArguments.first as Map);
    }

    // Verified per table in the database: uuid primary key with a default,
    // authenticated may insert id, no trigger rewrites it.
    for (final table in SupabaseReplayDispatcher.defaultAllowedTables) {
      test('$table: row id = request id; a second send (23505 on the primary '
          'key) counts as done', () async {
        h.stubFrom(table);
        expect(await dispatcher.dispatch(insertOp(table)), isTrue);
        expect(sentRow(table)['id'], requestUuid);
        expect(sentRow(table)['title'], 'x');

        h.stubFrom(table, error: pkHit('${table}_pkey'));
        expect(await dispatcher.dispatch(insertOp(table)), isTrue);
      });
    }

    test('every allowed table is a client-named table', () {
      expect(SupabaseReplayDispatcher.defaultClientIdTables,
          SupabaseReplayDispatcher.defaultAllowedTables);
    });

    test('a key that is not a uuid → inserted as before, without an id',
        () async {
      h.stubFrom('todo_items');
      await dispatcher.dispatch(insertOp('todo_items', idempotencyKey: 'x-1'));
      expect(sentRow('todo_items').containsKey('id'), isFalse);
    });

    test('work_requests: unique (tenant_id, code) → refused, not retried',
        () async {
      h.stubFrom('work_requests',
          error: otherHit('uq_work_requests_tenant_code'));
      await expectLater(
        dispatcher.dispatch(insertOp('work_requests')),
        throwsA(isA<OfflineWriteRejected>()
            .having((e) => e.reason, 'reason', OperationRejection.conflict)),
      );
    });

    test('attendance_records: the same staff / day / entry time → done',
        () async {
      h.stubFrom('attendance_records',
          error: otherHit('attendance_records_staff_id_work_date_entry_time_key'));
      expect(await dispatcher.dispatch(insertOp('attendance_records')), isTrue);
    });

    test('an ordinary error is thrown as before (retry / back-off)', () async {
      h.stubFrom('calendar_events',
          error: const PostgrestException(message: 'timeout', code: '57014'));
      await expectLater(dispatcher.dispatch(insertOp('calendar_events')),
          throwsA(isA<PostgrestException>()));
    });

    test('RPC: client_request_id_conflict (23505) → refused for good',
        () async {
      h.stubRpc('fn_ppm_log_work',
          error: const PostgrestException(
              message: 'client_request_id_conflict', code: '23505'));
      final op = PendingOperation.rpc(
        id: 'op-2',
        function: 'fn_ppm_log_work',
        params: {'p_submission_id': 's1', 'p_hours_spent': 1},
        createdAt: createdAt,
        idempotencyKey: requestUuid,
      );
      await expectLater(
        dispatcher.dispatch(op),
        throwsA(isA<OfflineWriteRejected>()
            .having((e) => e.messageKey, 'key', 'offline.rejected.duplicate')),
      );
    });

    test('RPC: an ordinary error is thrown as before', () async {
      h.stubRpc('fn_crm_log_activity',
          error: const PostgrestException(message: 'timeout', code: '57014'));
      final op = PendingOperation.rpc(
        id: 'op-3',
        function: 'fn_crm_log_activity',
        params: {'p_subject': 'call'},
        createdAt: createdAt,
      );
      await expectLater(
          dispatcher.dispatch(op), throwsA(isA<PostgrestException>()));
    });
  });

  group('leave request and punch replay (HrEssService)', () {
    late SupabaseHarness h;
    late HrEssService service;

    setUp(() {
      h = SupabaseHarness();
      h.stubCurrentUser(id: 'u1');
      final tenant = _MockTenantService();
      when(() => tenant.currentTenantId).thenReturn('tenant-1');
      GetIt.instance.registerSingleton<TenantService>(tenant);
      service = HrEssService(supabase: h.client);
    });

    tearDown(() => GetIt.instance.reset());

    PendingOperation queued(String type, Map<String, dynamic> data,
            {String? idempotencyKey = requestUuid}) =>
        PendingOperation(
          id: 'op-1',
          type: PendingOperationType.create,
          entityType: type,
          data: data,
          createdAt: createdAt,
          idempotencyKey: idempotencyKey,
        );

    Map<String, dynamic> sentRow(String table) {
      final insert = h.queryByTable[table]!.calls
          .firstWhere((c) => c.memberName == #insert);
      return Map<String, dynamic>.from(insert.positionalArguments.first as Map);
    }

    final leave = {
      'tenant_id': 'tenant-1',
      'staff_id': 's1',
      'leave_type_id': 'lt1',
      'start_date': '2026-12-10',
      'end_date': '2026-12-11',
      'status': 'pending',
    };
    final punch = {
      'tenant_id': 'tenant-1',
      'staff_id': 's1',
      'work_date': '2026-12-03',
      'entry_time': '2026-12-03T06:00:00.000Z',
      'source': 'manual',
    };

    test('leave: inserted under the request id', () async {
      h.stubFrom('leave_requests', result: <String, dynamic>{'id': requestUuid});
      expect(
          await service
              .replayCreateLeave(queued(kLeaveRequestCreateOpType, leave)),
          isTrue);
      expect(sentRow('leave_requests')['id'], requestUuid);
      expect(sentRow('leave_requests')['staff_id'], 's1');
    });

    test('leave: second send (primary key) → done', () async {
      h.stubFrom('leave_requests', error: pkHit('leave_requests_pkey'));
      expect(
          await service
              .replayCreateLeave(queued(kLeaveRequestCreateOpType, leave)),
          isTrue);
    });

    test('leave: record queued by an older build (no uuid key) → no id',
        () async {
      h.stubFrom('leave_requests', result: <String, dynamic>{'id': 'new'});
      await service.replayCreateLeave(
          queued(kLeaveRequestCreateOpType, leave, idempotencyKey: null));
      expect(sentRow('leave_requests').containsKey('id'), isFalse);
    });

    test('leave: another unique violation → refused, not retried', () async {
      h.stubFrom('leave_requests', error: otherHit('some_other_key'));
      await expectLater(
        service.replayCreateLeave(queued(kLeaveRequestCreateOpType, leave)),
        throwsA(isA<OfflineWriteRejected>()),
      );
    });

    test('leave: too few days left → refused with the numbers, not retried',
        () async {
      h.stubFrom('leave_requests',
          error: const PostgrestException(
              message: 'leave_requests: insufficient leave balance',
              code: '23514',
              details: 'ERR_LEAVE_BALANCE',
              hint: '{"left":1,"asked":4,"type":"Annual","year":2026}'));
      await expectLater(
        service.replayCreateLeave(queued(kLeaveRequestCreateOpType, leave)),
        throwsA(isA<OfflineWriteRejected>()
            .having((e) => e.reason, 'reason', OperationRejection.invalid)
            .having((e) => e.messageKey, 'key', 'leave.refusal.balance.own')
            .having((e) => e.params['left'], 'left', '1')),
      );
    });

    test('leave: an ordinary error is thrown (retry)', () async {
      h.stubFrom('leave_requests',
          error: const PostgrestException(message: 'timeout', code: '57014'));
      await expectLater(
        service.replayCreateLeave(queued(kLeaveRequestCreateOpType, leave)),
        throwsA(isA<PostgrestException>()),
      );
    });

    test('punch: inserted under the request id', () async {
      h.stubFrom('attendance_records');
      expect(await service.replayPunch(queued(kPunchCreateOpType, punch)),
          isTrue);
      expect(sentRow('attendance_records')['id'], requestUuid);
      expect(sentRow('attendance_records')['entry_time'],
          '2026-12-03T06:00:00.000Z');
    });

    test('punch: second send (primary key, or the same staff / day / entry '
        'time) → done', () async {
      h.stubFrom('attendance_records', error: pkHit('attendance_records_pkey'));
      expect(await service.replayPunch(queued(kPunchCreateOpType, punch)),
          isTrue);
      h.stubFrom('attendance_records',
          error: otherHit('attendance_records_staff_id_work_date_entry_time_key'));
      expect(await service.replayPunch(queued(kPunchCreateOpType, punch)),
          isTrue);
    });

    test('punch: a locked month (55000) is thrown as before', () async {
      h.stubFrom('attendance_records',
          error: const PostgrestException(message: 'period_locked', code: '55000'));
      await expectLater(
        service.replayPunch(queued(kPunchCreateOpType, punch)),
        throwsA(isA<PostgrestException>()),
      );
    });
  });

  group('the outbox notice for a conflict', () {
    final op = PendingOperation.tableInsert(
      id: 'op-1',
      table: 'work_requests',
      row: const {},
      createdAt: createdAt,
    );

    test('one-time "rejected" notice with the reason (English fallback)', () {
      final r = RejectedOperation(
        op,
        OperationRejection.conflict,
        messageKey: ClientRowId.duplicateKey,
        fallback: ClientRowId.duplicateFallback,
      );
      expect(r.message, ClientRowId.duplicateFallback);
      expect(r.message, contains('conflicting entry'));
    });

    test('a conflict from a queued insert leaves the queue after ONE attempt',
        () async {
      // The sync loop drops a handler's OfflineWriteRejected without a retry
      // (offline_sync_rejection_test.dart); here the throw itself.
      final refused = ClientRowId.rejectionFor(
          otherHit('uq_work_requests_tenant_code'))!;
      expect(refused.reason, OperationRejection.conflict);
      expect(refused.messageKey, 'offline.rejected.duplicate');
      expect(refused.detail, contains('23505'));
    });
  });
}
