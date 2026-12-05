import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/secure_storage_channel_mock.dart';

class _MockConnectivity extends Mock implements ConnectivityService {}

/// Offline queue ownership (PM decision 2026-12-05): every queued write
/// carries the user (and tenant) that created it; another user's writes are
/// neither sent nor deleted; writes from an older build (no owner) are
/// adopted only by the last user who signed in on the device. Test data is
/// tagged `[AI-TEST]`; user / tenant ids are plain placeholders.
void main() {
  const userA = 'user-a';
  const userB = 'user-b';
  const tenant1 = 'tenant-1';
  const tenant2 = 'tenant-2';

  late Directory tempDir;
  late _MockConnectivity connectivity;
  late OfflineSyncService sync;
  late InMemoryQueueOwnerMemory memory;
  QueueOwner? owner;
  late List<String?> sent;

  Future<OfflineSyncService> start() async {
    final s = OfflineSyncService(
      connectivityService: connectivity,
      currentOwner: () => owner,
      ownerMemory: memory,
    );
    await s.initialize();
    s.registerHandler('test.write', (op) async {
      sent.add(op.entityId);
      return true;
    });
    return s;
  }

  Future<void> online(bool on) async {
    when(() => connectivity.isOnline).thenReturn(on);
    when(() => connectivity.isOffline).thenReturn(!on);
  }

  Future<PendingOperation> enqueue(String entityId, {String? key}) =>
      sync.addOperation(
        type: PendingOperationType.update,
        entityType: 'test.write',
        entityId: entityId,
        data: {'note': '[AI-TEST] $entityId'},
        idempotencyKey: key,
      );

  /// A record as an older build wrote it: no owner fields at all.
  Future<void> putLegacy(String id, String entityId) async {
    final box = Hive.box<String>('ptb_pending_operations');
    await box.put(
        id,
        jsonEncode({
          'id': id,
          'type': 'UPDATE',
          'entity_type': 'test.write',
          'entity_id': entityId,
          'data': {'note': '[AI-TEST] legacy'},
          'created_at': DateTime.utc(2026, 11, 30).toIso8601String(),
          'retry_count': 0,
          'status': 'PENDING',
        }));
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ptb_queue_owner_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
    mockFlutterSecureStorageChannel();
    connectivity = _MockConnectivity();
    await online(false);
    when(() => connectivity.statusStream)
        .thenAnswer((_) => const Stream<ConnectivityInfo>.empty());
    memory = InMemoryQueueOwnerMemory();
    owner = null;
    sent = [];
    sync = await start();
    await Hive.box<String>('ptb_pending_operations').clear();
  });

  tearDown(() async {
    await sync.dispose();
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  group('stamping', () {
    test('a queued write carries the signed-in user and tenant', () async {
      owner = const QueueOwner(userA, tenant1);
      final op = await enqueue('rec-1');
      expect(op.ownerUserId, userA);
      expect(op.ownerTenantId, tenant1);

      final stored = PendingOperation.fromJson(jsonDecode(
              Hive.box<String>('ptb_pending_operations').get(op.id)!)
          as Map<String, dynamic>);
      expect(stored.ownerUserId, userA);
      expect(stored.ownerTenantId, tenant1);
    });

    test('a record without owner fields reads as unowned', () {
      final op = PendingOperation.fromJson({
        'id': 'x',
        'type': 'UPDATE',
        'entity_type': 'test.write',
        'data': <String, dynamic>{},
        'owner_user_id': '',
      });
      expect(op.ownerUserId, isNull);
      expect(op.ownerTenantId, isNull);
    });

    test('the same idempotency key of ANOTHER user is a separate write',
        () async {
      owner = const QueueOwner(userA, tenant1);
      final a = await enqueue('rec-1', key: 'save-1');
      owner = const QueueOwner(userB, tenant1);
      final b = await enqueue('rec-1', key: 'save-1');
      expect(b.id, isNot(a.id));
      expect(b.ownerUserId, userB);
    });
  });

  group('another user', () {
    test('writes of another user are not listed, not sent and not deleted; '
        'they are sent when that user signs in again', () async {
      owner = const QueueOwner(userA, tenant1);
      await enqueue('a-1');
      owner = const QueueOwner(userB, tenant1);
      await enqueue('b-1');

      expect((await sync.getPendingOperations()).map((o) => o.entityId),
          ['b-1']);
      expect(await sync.pendingCount, 1);
      expect(await sync.heldCount, 1);

      await online(true);
      final r = await sync.syncPendingOperations();
      expect(r.processed, 1);
      expect(sent, ['b-1']);
      expect(await sync.heldCount, 1, reason: 'user A\'s write is still held');

      // B signs out: nothing is sent.
      owner = null;
      await sync.syncPendingOperations();
      expect(sent, ['b-1']);
      expect(await sync.pendingCount, 0);

      // A signs in again: A's write goes out.
      owner = const QueueOwner(userA, tenant1);
      await sync.bindCurrentOwner();
      await settle();
      expect(sent, ['b-1', 'a-1']);
      expect(await sync.heldCount, 0);
      expect(await sync.pendingCount, 0);
    });

    test('remove / retry / clear by another user leave the held write alone',
        () async {
      owner = const QueueOwner(userA, tenant1);
      final a = await enqueue('a-1');
      owner = const QueueOwner(userB, tenant1);
      await enqueue('b-1');

      await sync.removeOperation(a.id);
      await sync.retryOperation(a.id);
      await sync.clearAllOperations();

      final box = Hive.box<String>('ptb_pending_operations');
      expect(box.get(a.id), isNotNull);
      expect(await sync.pendingCount, 0);
      expect(await sync.heldCount, 1);
    });

    test('a user change DURING a sync stops the remaining writes of the '
        'previous user', () async {
      owner = const QueueOwner(userA, tenant1);
      await enqueue('a-1');
      await enqueue('a-2');
      sync.registerHandler('test.write', (op) async {
        sent.add(op.entityId);
        owner = const QueueOwner(userB, tenant1); // B took over mid-sync
        return true;
      });
      await online(true);
      await sync.syncPendingOperations();
      expect(sent, ['a-1']);

      owner = const QueueOwner(userA, tenant1);
      expect((await sync.getPendingOperations()).map((o) => o.entityId),
          ['a-2']);
    });

    test('nobody signed in: nothing is sent', () async {
      owner = const QueueOwner(userA, tenant1);
      await enqueue('a-1');
      owner = null;
      await online(true);
      final r = await sync.syncPendingOperations();
      expect(r.processed, 0);
      expect(sent, isEmpty);
    });
  });

  group('tenant', () {
    test('a write queued in tenant 1 waits while tenant 2 is active', () async {
      owner = const QueueOwner(userA, tenant1);
      await enqueue('t1');
      owner = const QueueOwner(userA, tenant2);
      await online(true);
      await sync.syncPendingOperations();
      expect(sent, isEmpty);

      owner = const QueueOwner(userA, tenant1);
      await sync.bindCurrentOwner();
      await settle();
      expect(sent, ['t1']);
    });
  });

  group('writes from an older build (no owner)', () {
    test('restored session on the first start after the upgrade: the last '
        'signed-in user adopts them', () async {
      await putLegacy('legacy-1', 'old-1');
      owner = const QueueOwner(userA, tenant1);
      expect(await sync.pendingCount, 0);

      await online(true);
      await sync.bindCurrentOwner(restoredSession: true);
      await settle();
      expect(sent, ['old-1']);
      expect(await memory.lastUserId(), userA);
      expect(await memory.legacyResolved(), isTrue);
    });

    test('remembered last user signs in: adopted', () async {
      memory = InMemoryQueueOwnerMemory(lastUserId: userA);
      await sync.dispose();
      sync = await start();
      await putLegacy('legacy-1', 'old-1');
      owner = const QueueOwner(userA, tenant1);
      await sync.bindCurrentOwner();
      final ops = await sync.getPendingOperations();
      expect(ops.single.ownerUserId, userA);
      expect(ops.single.ownerTenantId, isNull);
    });

    test('a different user than the remembered one: held for good', () async {
      memory = InMemoryQueueOwnerMemory(lastUserId: userA);
      await sync.dispose();
      sync = await start();
      await putLegacy('legacy-1', 'old-1');

      await online(true);
      owner = const QueueOwner(userB, tenant1);
      await sync.bindCurrentOwner(restoredSession: true);
      await settle();
      expect(sent, isEmpty);
      expect(await sync.heldCount, 1);

      // The decision is taken once: A signing in later does not adopt them.
      owner = const QueueOwner(userA, tenant1);
      await sync.bindCurrentOwner();
      await settle();
      expect(sent, isEmpty);
      expect(await sync.heldCount, 1);
      expect(Hive.box<String>('ptb_pending_operations').get('legacy-1'),
          isNotNull, reason: 'held, never deleted');
    });

    test('a fresh sign-in with nothing remembered: held, even for the same '
        'user signing in again later', () async {
      await putLegacy('legacy-1', 'old-1');
      await online(true);
      owner = const QueueOwner(userA, tenant1);
      await sync.bindCurrentOwner();
      await settle();
      expect(sent, isEmpty);

      await sync.bindCurrentOwner(restoredSession: true);
      await settle();
      expect(sent, isEmpty);
      expect(await sync.heldCount, 1);
    });
  });

  test('without an owner resolver the queue is shared (previous behaviour)',
      () async {
    await sync.dispose();
    final shared = OfflineSyncService(connectivityService: connectivity);
    await shared.initialize();
    await putLegacy('legacy-1', 'old-1');
    expect(await shared.pendingCount, 1);
    expect(await shared.heldCount, 0);
    expect(shared.enforcesOwnership, isFalse);
    sync = shared;
  });
}
