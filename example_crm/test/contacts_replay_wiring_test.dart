import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_crm/config/crm_screens.dart';

class _Queue extends Fake implements OfflineSyncService {
  final Map<String, OperationHandler> handlers = {};
  final List<Set<String>> syncs = [];

  @override
  void registerHandler(String entityType, OperationHandler handler) =>
      handlers[entityType] = handler;

  @override
  Future<SyncResult> syncPendingOperations({bool dueOnly = false}) async {
    syncs.add(handlers.keys.toSet());
    return SyncResult(success: true, message: '', processed: 0, failed: 0);
  }
}

/// A contact added without a network is kept on the device. It was sent only
/// after somebody added another contact in the same run of the app; now the
/// app can send it from its start on.
void main() {
  tearDown(sl.reset);

  test('the start of the app connects the queued contacts and sends them', () {
    final queue = _Queue();
    sl.registerSingleton<OfflineSyncService>(queue);
    registerCrmScreens();
    expect(queue.handlers.keys, contains('crm_contact_create'));
    expect(queue.syncs.single, contains('crm_contact_create'),
        reason: 'the queue ran at the start of the core, before this handler');
  });
}
