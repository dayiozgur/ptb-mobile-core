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

/// A queued write the server refuses for good (locked payroll month `55000`,
/// not allowed `42501`) must not be retried: it leaves the queue and the user
/// is told once.
void main() {
  late Directory tempDir;
  late _MockConnectivity connectivity;
  late OfflineSyncService sync;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ptb_offline_rej_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
    mockFlutterSecureStorageChannel();
    connectivity = _MockConnectivity();
    when(() => connectivity.isOnline).thenReturn(false);
    when(() => connectivity.statusStream)
        .thenAnswer((_) => const Stream<ConnectivityInfo>.empty());
    sync = OfflineSyncService(connectivityService: connectivity);
    await sync.initialize();
    await sync.clearAllOperations();
  });

  tearDown(() async {
    await sync.dispose();
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  Future<void> enqueuePunch() => sync.addOperation(
        type: PendingOperationType.create,
        entityType: kPunchCreateOpType,
        data: {'work_date': '2026-10-31', 'source': 'manual'},
      );

  for (final c in [
    (
      code: '55000',
      message: 'period_locked',
      reason: OperationRejection.periodLocked
    ),
    (
      code: '42501',
      message: 'new row violates row-level security policy',
      reason: OperationRejection.denied
    ),
  ]) {
    test('${c.code} → removed from the queue, not retried, reported once',
        () async {
      await enqueuePunch();
      var calls = 0;
      sync.registerHandler(kPunchCreateOpType, (op) async {
        calls++;
        throw PostgrestException(message: c.message, code: c.code);
      });
      final seen = <RejectedOperation>[];
      final sub = sync.operationRejectedStream.listen(seen.add);
      when(() => connectivity.isOnline).thenReturn(true);

      final first = await sync.syncPendingOperations();
      final second = await sync.syncPendingOperations();
      await Future<void>.delayed(Duration.zero);

      expect(calls, 1, reason: 'a permanent refusal is never retried');
      expect(first.rejected, 1);
      expect(first.success, isFalse);
      expect(second.processed + second.failed + second.rejected, 0);
      expect(await sync.getPendingOperations(), isEmpty);
      expect(seen.single.reason, c.reason);
      expect(seen.single.operation.entityType, kPunchCreateOpType);
      expect(seen.single.message, isNotEmpty);

      final unseen = sync.takeUnseenRejections();
      expect(unseen.single.reason, c.reason);
      expect(sync.takeUnseenRejections(), isEmpty);
      await sub.cancel();
    });
  }

  test(
      'a unique violation on a non-key constraint → refused once, not retried '
      'three times, one "duplicate" notice', () async {
    await enqueuePunch();
    var calls = 0;
    sync.registerHandler(kPunchCreateOpType, (op) async {
      calls++;
      await ClientRowId.insertOnce(() async => throw const PostgrestException(
          message:
              'duplicate key value violates unique constraint "uq_work_requests_tenant_code"',
          details: 'Key (tenant_id, code)=(t, WR-1) already exists.',
          code: '23505'));
      return true;
    });
    when(() => connectivity.isOnline).thenReturn(true);

    final first = await sync.syncPendingOperations();
    await sync.syncPendingOperations();
    await sync.syncPendingOperations();

    expect(calls, 1);
    expect(first.rejected, 1);
    expect(await sync.getPendingOperations(), isEmpty);
    expect(await sync.getDeadLetteredOperations(), isEmpty);
    final unseen = sync.takeUnseenRejections();
    expect(unseen.single.reason, OperationRejection.conflict);
    expect(unseen.single.messageKey, 'offline.rejected.duplicate');
    expect(unseen.single.message, contains('conflicting entry'));
  });

  test('an ordinary failure still retries (not dropped)', () async {
    await enqueuePunch();
    sync.registerHandler(kPunchCreateOpType, (op) async {
      throw const PostgrestException(message: 'timeout', code: '57014');
    });
    when(() => connectivity.isOnline).thenReturn(true);
    final r = await sync.syncPendingOperations();
    expect(r.failed, 1);
    expect(r.rejected, 0);
    final pending = await sync.getPendingOperations();
    expect(pending.single.retryCount, 1);
    expect(sync.takeUnseenRejections(), isEmpty);
  });

  test(
      'replayed fn_pdks_geo_punch answering period_locked is rejected, not "done"',
      () async {
    final h = SupabaseHarness();
    h.stubRpc('fn_pdks_geo_punch',
        result: {'ok': false, 'error': 'period_locked'});
    sync.registerDefaultHandler(SupabaseReplayDispatcher(h.client).dispatch);
    await sync
        .enqueueRpc(function: 'fn_pdks_geo_punch', params: {'p_event': 'in'});
    when(() => connectivity.isOnline).thenReturn(true);

    final r = await sync.syncPendingOperations();
    expect(r.rejected, 1);
    expect(r.processed, 0);
    expect(await sync.getPendingOperations(), isEmpty);
    expect(sync.takeUnseenRejections().single.reason,
        OperationRejection.periodLocked);
  });
}
