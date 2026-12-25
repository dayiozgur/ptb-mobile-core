import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/secure_storage_channel_mock.dart';
import '../../helpers/supabase_fakes.dart';

class _MockConnectivity extends Mock implements ConnectivityService {}

/// The durable write queue: what survives a restart, idempotent enqueue,
/// retry with back-off, refusals told to the person, the pending count, and
/// the FixFlow status-change REQUEST that rides on it. Test data is tagged
/// `[AI-TEST]`.
void main() {
  late Directory tempDir;
  late _MockConnectivity connectivity;
  late OfflineSyncService sync;
  late DateTime now;

  Future<OfflineSyncService> start() async {
    final s = OfflineSyncService(
      connectivityService: connectivity,
      backoffBase: const Duration(seconds: 15),
      backoffMax: const Duration(minutes: 5),
      clock: () => now,
    );
    await s.initialize();
    return s;
  }

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ptb_queue_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
    mockFlutterSecureStorageChannel();
    now = DateTime.utc(2026, 12, 3, 9);
    connectivity = _MockConnectivity();
    when(() => connectivity.isOnline).thenReturn(false);
    when(() => connectivity.isOffline).thenReturn(true);
    when(() => connectivity.statusStream)
        .thenAnswer((_) => const Stream<ConnectivityInfo>.empty());
    sync = await start();
    await sync.clearAllOperations();
  });

  tearDown(() async {
    await sync.dispose();
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  Future<PendingOperation> enqueue({String? key, String entityId = 'rec-1'}) =>
      sync.addOperation(
        type: PendingOperationType.update,
        entityType: 'test.write',
        entityId: entityId,
        data: {'note': '[AI-TEST] note'},
        idempotencyKey: key,
      );

  group('idempotency', () {
    test('every queued write gets a client-generated key', () async {
      final a = await enqueue();
      final b = await enqueue();
      expect(a.idempotencyKey, isNotEmpty);
      expect(b.idempotencyKey, isNotEmpty);
      expect(a.idempotencyKey, isNot(b.idempotencyKey));
    });

    test('the same key is queued once (a repeated "save" adds nothing)',
        () async {
      final first = await enqueue(key: 'save-42');
      final again = await enqueue(key: 'save-42');
      expect(again.id, first.id);
      expect(await sync.pendingCount, 1);
      expect(sync.pendingCountListenable.value, 1);
    });
  });

  group('persistence', () {
    test('a queued write survives a restart with its key and payload',
        () async {
      final op = await enqueue(key: 'k-restart');
      await sync.dispose();
      sync = await start();

      final restored = (await sync.getPendingOperations()).single;
      expect(restored.id, op.id);
      expect(restored.idempotencyKey, 'k-restart');
      expect(restored.entityId, 'rec-1');
      expect(restored.data, {'note': '[AI-TEST] note'});
      expect(sync.pendingCountListenable.value, 1);
    });

    test('a write that was being sent when the app died is sent again',
        () async {
      final op = await enqueue(key: 'k-crash');
      // What is on disk when the process dies mid-send: the record marked
      // "processing" — which the queue does not list.
      final box = Hive.box<String>('ptb_pending_operations');
      await box.put(
          op.id, jsonEncode({...op.toJson(), 'status': 'PROCESSING'}));
      expect(await sync.getPendingOperations(), isEmpty);

      await sync.dispose();
      sync = await start();
      final ops = await sync.getPendingOperations();
      expect(ops, hasLength(1));
      expect(ops.single.idempotencyKey, 'k-crash');
      expect(ops.single.status, PendingOperationStatus.pending);
      expect(sync.pendingCountListenable.value, 1);
    });
  });

  group('retry with back-off', () {
    test('wait doubles and is capped', () {
      expect(sync.backoffFor(1), const Duration(seconds: 15));
      expect(sync.backoffFor(2), const Duration(seconds: 30));
      expect(sync.backoffFor(3), const Duration(seconds: 60));
      expect(sync.backoffFor(10), const Duration(minutes: 5));
    });

    test('a failed write waits before the next AUTOMATIC attempt; a reconnect '
        '(explicit sync) does not wait', () async {
      await enqueue();
      var calls = 0;
      var fail = true;
      sync.registerHandler('test.write', (op) async {
        calls++;
        if (fail) throw Exception('network down');
        return true;
      });
      when(() => connectivity.isOnline).thenReturn(true);

      await sync.syncPendingOperations();
      expect(calls, 1);
      final waiting = (await sync.getPendingOperations()).single;
      expect(waiting.retryCount, 1);
      expect(waiting.nextAttemptAt, now.add(const Duration(seconds: 15)));
      expect(waiting.lastError, contains('network down'));

      // Automatic path before the wait is over: not tried.
      now = now.add(const Duration(seconds: 10));
      await sync.syncPendingOperations(dueOnly: true);
      expect(calls, 1);

      // … after it: tried (fails again → the wait doubles).
      now = now.add(const Duration(seconds: 6));
      await sync.syncPendingOperations(dueOnly: true);
      expect(calls, 2);
      expect((await sync.getPendingOperations()).single.nextAttemptAt,
          now.add(const Duration(seconds: 30)));

      // Reconnect: tried at once, whatever the wait.
      fail = false;
      final r = await sync.syncPendingOperations();
      expect(calls, 3);
      expect(r.processed, 1);
      expect(await sync.pendingCount, 0);
      expect(sync.pendingCountListenable.value, 0);
    });

    test('after the last attempt the write stays visible; "try again" starts '
        'over, "discard" removes it', () async {
      final op = await enqueue();
      var fail = true;
      sync.registerHandler('test.write', (op) async {
        if (fail) throw Exception('still down');
        return true;
      });
      when(() => connectivity.isOnline).thenReturn(true);
      for (var i = 0; i < OfflineSyncService.maxRetries + 2; i++) {
        await sync.syncPendingOperations();
      }
      final dead = (await sync.getDeadLetteredOperations()).single;
      expect(dead.retryCount, OfflineSyncService.maxRetries);
      expect(sync.pendingCountListenable.value, 1); // still shown as pending

      fail = false;
      await sync.retryOperation(op.id);
      expect(await sync.pendingCount, 0);

      final other = await enqueue(entityId: 'rec-2');
      await sync.removeOperation(other.id);
      expect(sync.pendingCountListenable.value, 0);
    });

    test('a newly queued write does not re-send one that is still waiting',
        () async {
      await enqueue(entityId: 'rec-1');
      final tried = <String?>[];
      sync.registerHandler('test.write', (op) async {
        tried.add(op.entityId);
        if (op.entityId == 'rec-1') throw Exception('down');
        return true;
      });
      when(() => connectivity.isOnline).thenReturn(true);
      await sync.syncPendingOperations();
      expect(tried, ['rec-1']);

      final sent = sync.operationCompletedStream.first;
      await enqueue(entityId: 'rec-2'); // triggers an automatic sync
      await sent;
      expect(tried, ['rec-1', 'rec-2']);
    });
  });

  group('refusals', () {
    test('a handler\'s OfflineWriteRejected removes the write and tells the '
        'person once, with the handler\'s own text', () async {
      await enqueue();
      var calls = 0;
      sync.registerHandler('test.write', (op) async {
        calls++;
        throw const OfflineWriteRejected(
          OperationRejection.conflict,
          messageKey: 'test.conflict',
          fallback: 'Change for {{code}} was not applied.',
          params: {'code': 'TKT-0007'},
        );
      });
      final seen = <RejectedOperation>[];
      final sub = sync.operationRejectedStream.listen(seen.add);
      when(() => connectivity.isOnline).thenReturn(true);

      final first = await sync.syncPendingOperations();
      await sync.syncPendingOperations();
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(calls, 1); // never retried
      expect(first.rejected, 1);
      expect(await sync.pendingCount, 0);
      expect(seen.single.reason, OperationRejection.conflict);
      expect(seen.single.message, 'Change for TKT-0007 was not applied.');
      expect(sync.takeUnseenRejections(), hasLength(1));
      expect(sync.takeUnseenRejections(), isEmpty);
    });

    test('general texts of the two new reasons', () {
      final op = PendingOperation(
          id: '1',
          type: PendingOperationType.update,
          entityType: 't',
          data: const {},
          createdAt: now);
      expect(RejectedOperation(op, OperationRejection.conflict).message,
          contains('changed by someone else'));
      expect(RejectedOperation(op, OperationRejection.invalid).message,
          contains('refused by the server'));
    });
  });

  group('FixFlow status-change request', () {
    late SupabaseHarness h;
    late FixflowStatusService status;
    String? serverStatus;

    setUp(() {
      h = SupabaseHarness();
      serverStatus = null;
      status = FixflowStatusService(
        supabase: h.client,
        session: FixflowSession.fixed(userId: 'u1', tenantId: 't1'),
        offlineSync: sync,
        isOffline: () => connectivity.isOffline,
        currentStatus: (_, __) async => serverStatus,
      );
      sync.registerHandler(
          kFixflowTransitionOpType, (op) => status.replayTransition(op));
    });

    Future<bool> request(
            {String from = 'assigned',
            String to = 'in_progress',
            String? comment}) =>
        status.requestTransition(
          entityType: 'ticket',
          entityId: 'tk1',
          fromStatus: from,
          toStatus: to,
          toStatusName: 'In progress',
          comment: comment,
          label: 'TKT-0007',
        );

    FunctionException refusal(int http, String code) => FunctionException(
        status: http,
        details: {
          'error': {'code': code, 'message': '[AI-TEST] $code'}
        });

    // Until 2026-12-26 the direct change named no status: it was applied on
    // top of whatever a second phone had done meanwhile.
    test('online: sent now, nothing queued, with the status it was made on',
        () async {
      when(() => connectivity.isOffline).thenReturn(false);
      h.stubFunction('status-transition', data: {'success': true});
      expect(await request(comment: ' [AI-TEST] on my way '), isFalse);
      final body = h.capturedFunctionBody('status-transition')!;
      expect(body.remove('clientRequestId'), isNotEmpty);
      expect(body, {
        'entityType': 'ticket',
        'entityId': 'tk1',
        'toStatus': 'in_progress',
        'comment': '[AI-TEST] on my way',
        'expectedStatus': 'assigned',
      });
      expect(await sync.pendingCount, 0);
    });

    test('online, but the answer is lost: kept, with the same id', () async {
      when(() => connectivity.isOffline).thenReturn(false);
      h.stubFunction('status-transition',
          error: const SocketException('gone'));
      expect(await request(), isTrue);
      final first = h.capturedFunctionBody('status-transition')!;
      final op = (await status.pendingTransitions('tk1')).single;
      expect(op.clientRequestId, first['clientRequestId']);
      expect(op.data['fromStatus'], 'assigned');
    });

    test('online and refused: said at once, nothing is kept', () async {
      when(() => connectivity.isOffline).thenReturn(false);
      h.stubFunction('status-transition',
          error: refusal(409, 'ERR_STATUS_CHANGED'));
      await expectLater(
          request(),
          throwsA(isA<FixflowTransitionException>()
              .having((e) => e.code, 'code', 'ERR_STATUS_CHANGED')));
      expect(await sync.pendingCount, 0);
    });

    test('a day without a connection: start, then done, sent in that order',
        () async {
      await request(comment: '[AI-TEST] started');
      await request(from: 'in_progress', to: 'resolved');
      expect((await status.pendingTransitions('tk1')).last.typed,
          'In progress'); // the name given with the request
      h.stubFunction('status-transition', data: {'success': true});
      when(() => connectivity.isOnline).thenReturn(true);
      expect((await sync.syncPendingOperations()).processed, 2);
      final bodies = verify(() => h.functions
              .invoke('status-transition', body: captureAny(named: 'body')))
          .captured;
      expect([
        for (final b in bodies) (b['expectedStatus'], b['toStatus']),
      ], [
        ('assigned', 'in_progress'),
        ('in_progress', 'resolved'),
      ]);
    });

    test('offline: kept as a request; none beside it from the old status',
        () async {
      expect(await request(comment: '[AI-TEST] on my way'), isTrue);
      final op = (await status.pendingTransitions('tk1')).single;
      expect(op.entityType, kFixflowTransitionOpType);
      expect(op.idempotencyKey, isNotEmpty);
      expect(op.data, {
        'entityType': 'ticket',
        'entityId': 'tk1',
        'fromStatus': 'assigned',
        'toStatus': 'in_progress',
        'toStatusName': 'In progress',
        'comment': '[AI-TEST] on my way',
        'label': 'TKT-0007',
      });
      await expectLater(
        request(to: 'resolved'),
        throwsA(isA<FixflowTransitionException>()
            .having((e) => e.pendingExists, 'pendingExists', isTrue)),
      );
      expect(await sync.pendingCount, 1);
    });

    test('reconnect: sent to the Edge Function with the status it was decided '
        'on (expectedStatus) and the request id — never a table write',
        () async {
      await request(comment: '[AI-TEST] on my way');
      final queued = (await status.pendingTransitions('tk1')).single;
      expect(queued.clientRequestId, isNotNull);
      h.stubFunction('status-transition', data: {'success': true});
      when(() => connectivity.isOnline).thenReturn(true);
      final r = await sync.syncPendingOperations();
      expect(r.processed, 1);
      expect(h.capturedFunctionBody('status-transition'), {
        'entityType': 'ticket',
        'entityId': 'tk1',
        'toStatus': 'in_progress',
        'comment': '[AI-TEST] on my way',
        'expectedStatus': 'assigned',
        // the queue's key: the server answers a repeated send, see
        // offline_request_id_test.dart
        'clientRequestId': queued.clientRequestId,
      });
      expect(h.queryByTable, isEmpty);
      expect(await sync.pendingCount, 0);
    });

    test('sent twice (first answer lost): the second answer "status changed" '
        'with the record already in the requested status counts as done',
        () async {
      await request();
      h.stubFunction('status-transition',
          error: refusal(409, 'ERR_STATUS_CHANGED'));
      serverStatus = 'in_progress';
      when(() => connectivity.isOnline).thenReturn(true);
      final seen = <RejectedOperation>[];
      final sub = sync.operationRejectedStream.listen(seen.add);
      final r = await sync.syncPendingOperations();
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(r.processed, 1);
      expect(r.rejected, 0);
      expect(seen, isEmpty);
      expect(await sync.pendingCount, 0);
    });

    test('conflict: someone else moved the record → removed, the person is '
        'told which ticket', () async {
      await request();
      h.stubFunction('status-transition',
          error: refusal(409, 'ERR_STATUS_CHANGED'));
      serverStatus = 'cancelled';
      when(() => connectivity.isOnline).thenReturn(true);
      final r = await sync.syncPendingOperations();
      expect(r.rejected, 1);
      final rejected = sync.takeUnseenRejections().single;
      expect(rejected.reason, OperationRejection.conflict);
      expect(rejected.message, contains('TKT-0007'));
      expect(rejected.message, contains('changed by someone else'));
      expect(rejected.typed, 'In progress');
      expect(await sync.pendingCount, 0);
    });

    for (final c in [
      (http: 403, code: 'ERR_FORBIDDEN', reason: OperationRejection.denied),
      (http: 400, code: 'ERR_INVALID_TRANSITION', reason: OperationRejection.invalid),
      (http: 400, code: 'ERR_COMMENT_REQUIRED', reason: OperationRejection.invalid),
      (http: 404, code: 'ERR_NOT_FOUND', reason: OperationRejection.invalid),
    ]) {
      test('${c.code} → refused for good (${c.reason.name}), not retried',
          () async {
        await request();
        h.stubFunction('status-transition', error: refusal(c.http, c.code));
        when(() => connectivity.isOnline).thenReturn(true);
        await sync.syncPendingOperations();
        await sync.syncPendingOperations();
        expect(sync.takeUnseenRejections().single.reason, c.reason);
        expect(await sync.pendingCount, 0);
        verify(() => h.functions.invoke('status-transition',
            body: any(named: 'body'))).called(1);
      });
    }

    test('a server fault (500) stays queued and is tried again later',
        () async {
      await request();
      h.stubFunction('status-transition', error: refusal(500, 'ERR_INTERNAL'));
      when(() => connectivity.isOnline).thenReturn(true);
      final r = await sync.syncPendingOperations();
      expect(r.failed, 1);
      final op = (await status.pendingTransitions('tk1')).single;
      expect(op.retryCount, 1);
      expect(op.nextAttemptAt, isNotNull);
      expect(sync.takeUnseenRejections(), isEmpty);
    });

    test('a licence refusal (402) pauses the queue without using an attempt',
        () async {
      await request();
      h.stubFunction('status-transition',
          error: const FunctionException(
              status: 402, details: {'code': 'ERR_ENTITLEMENT'}));
      when(() => connectivity.isOnline).thenReturn(true);
      final r = await sync.syncPendingOperations();
      expect(r.pausedForEntitlement, isTrue);
      expect((await status.pendingTransitions('tk1')).single.retryCount, 0);
    });

    test('the status could not be read after "status changed" → stays queued',
        () async {
      await request();
      h.stubFunction('status-transition',
          error: refusal(409, 'ERR_STATUS_CHANGED'));
      final s2 = FixflowStatusService(
        supabase: h.client,
        session: FixflowSession.fixed(userId: 'u1', tenantId: 't1'),
        offlineSync: sync,
        isOffline: () => true,
        currentStatus: (_, __) async => throw Exception('no network'),
      );
      sync.registerHandler(
          kFixflowTransitionOpType, (op) => s2.replayTransition(op));
      when(() => connectivity.isOnline).thenReturn(true);
      final r = await sync.syncPendingOperations();
      expect(r.failed, 1);
      expect(await sync.pendingCount, 1);
    });
  });
}
