import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'secure_storage_channel_mock.dart';

class FakeConnectivity extends Mock implements ConnectivityService {}

/// A real [OfflineSyncService] on a temporary folder: a clock and a
/// connection the test sets, and a restart of the app.
class OfflineQueueHarness {
  late Directory _dir;
  final connectivity = FakeConnectivity();
  late OfflineSyncService sync;
  DateTime now = DateTime.utc(2026, 12, 25, 7);
  QueueOwner? owner;
  void Function(OfflineSyncService)? _handlers;

  Future<void> setUp({
    QueueOwner? as,
    void Function(OfflineSyncService)? handlers,
  }) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    owner = as;
    _handlers = handlers;
    _dir = await Directory.systemTemp.createTemp('ptb_queue_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => _dir.path,
    );
    mockFlutterSecureStorageChannel();
    when(() => connectivity.statusStream)
        .thenAnswer((_) => const Stream<ConnectivityInfo>.empty());
    online = false;
    await _start();
    await sync.clearAllOperations();
  }

  set online(bool value) {
    when(() => connectivity.isOnline).thenReturn(value);
    when(() => connectivity.isOffline).thenReturn(!value);
  }

  Future<void> _start() async {
    sync = OfflineSyncService(
      connectivityService: connectivity,
      clock: () => now,
      currentOwner: owner == null ? null : () => owner,
    );
    _handlers?.call(sync);
    await sync.initialize();
  }

  Future<void> restart() async {
    await sync.dispose();
    await _start();
  }

  /// The connection is back: everything that waits is tried.
  Future<SyncResult> reconnect() {
    online = true;
    return sync.syncPendingOperations();
  }

  /// Until nothing waits any more (a write that is added starts its own pass).
  Future<void> drained() async {
    while (sync.isSyncing || await sync.pendingCount > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  Future<void> tearDown() async {
    await sync.dispose();
    await Hive.close();
    try {
      await _dir.delete(recursive: true);
    } catch (_) {}
  }
}
