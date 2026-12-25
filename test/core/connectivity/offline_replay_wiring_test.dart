import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/menu_shell_harness.dart';
import '../../helpers/secure_storage_channel_mock.dart';

class _Connectivity extends Mock implements ConnectivityService {}

/// What is queued without a network is really sent afterwards — through the
/// handlers the app registers at its start
/// ([CoreInitializer.registerOfflineReplayHandlers]), not through ones a test
/// brings along.
void main() {
  late Directory tempDir;
  late _Connectivity connectivity;
  late OfflineSyncService sync;
  late MenuShell shell;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ptb_offline_wiring_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
    mockFlutterSecureStorageChannel();
    // A user without any permission code: the page of the deals is refused.
    shell = setUpMenuShell([
      menuRow('home', path: '/t/home'),
      menuRow('deals', path: '/t/deals', permission: ['crm.view']),
    ], role: 'ROLE_USER');
    connectivity = _Connectivity();
    when(() => connectivity.isOnline).thenReturn(false);
    when(() => connectivity.isOffline).thenReturn(true);
    when(() => connectivity.statusStream)
        .thenAnswer((_) => const Stream<ConnectivityInfo>.empty());
    sync = OfflineSyncService(connectivityService: connectivity);
    await sync.initialize();
    await sync.clearAllOperations();
    // The messages of the queue in their neutral English form.
    sl.unregister<LocalizationService>();
    sl
      ..registerSingleton<SupabaseClient>(shell.server.client)
      ..registerSingleton<ConnectivityService>(connectivity)
      ..registerSingleton<OfflineSyncService>(sync);
    CoreInitializer.registerOfflineReplayHandlers(sync);
  });

  tearDown(() async {
    await sync.dispose();
    await Hive.close();
    await tearDownMenuShell();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  Future<SyncResult> reconnect() {
    when(() => connectivity.isOnline).thenReturn(true);
    when(() => connectivity.isOffline).thenReturn(false);
    return sync.syncPendingOperations();
  }

  List<Map<String, dynamic>> sent(String fn) => [
        for (final call in verify(() => shell.server.client
                .rpc<dynamic>(fn, params: captureAny(named: 'params')))
            .captured)
          Map<String, dynamic>.from(call as Map),
      ];

  test('hours logged without a network are sent, once, under their own id',
      () async {
    shell.server.stubRpc('fn_ppm_log_work', result: 'worklog-1');
    final saved = await WorklogService(supabase: shell.server.client)
        .logWork(submissionId: 'issue-1', hours: 1.5, note: 'pump');
    expect(saved, isTrue);

    final result = await reconnect();
    await sync.syncPendingOperations();
    expect(result.processed, 1);
    expect(await sync.getPendingOperations(), isEmpty);
    final call = sent('fn_ppm_log_work').single;
    expect(call['p_submission_id'], 'issue-1');
    expect(call['p_hours_spent'], 1.5);
    expect(call['p_client_request_id'], isNotEmpty);
  });

  test('a CRM activity logged without a network is sent', () async {
    shell.server.stubRpc('fn_crm_log_activity', result: 'activity-1');
    await sync.enqueueRpc(
        function: 'fn_crm_log_activity', params: {'p_subject': 'Call'});
    expect((await reconnect()).processed, 1);
    expect(await sync.getPendingOperations(), isEmpty);
    expect(sent('fn_crm_log_activity').single['p_subject'], 'Call');
  });

  test('a function that is not on the list is not called', () async {
    await sync.enqueueRpc(function: 'fn_not_ours', params: const {});
    expect((await reconnect()).processed, 0);
    verifyNever(() => shell.server.client
        .rpc<dynamic>('fn_not_ours', params: any(named: 'params')));
  });

  test(
      'a write of an app whose handler is not there yet waits and loses no '
      'attempt', () async {
    await sync.addOperation(
      type: PendingOperationType.create,
      entityType: 'app_own_record',
      data: const {'name': 'Ada'},
    );
    for (var i = 0; i <= OfflineSyncService.maxRetries; i++) {
      await reconnect();
    }
    final waiting = (await sync.getPendingOperations()).single;
    expect(waiting.retryCount, 0);
    expect(waiting.status, PendingOperationStatus.pending);

    // The app registers it: the write goes out.
    final names = <Object?>[];
    sync.registerHandler('app_own_record', (op) async {
      names.add(op.data['name']);
      return true;
    });
    expect((await sync.syncPendingOperations()).processed, 1);
    expect(names, ['Ada']);
  });

  test('hours for a week that was closed meanwhile: refused once, with the why',
      () async {
    shell.server.stubRpc('fn_ppm_log_work',
        error: const PostgrestException(
            message: 'ppm_timesheet_locked',
            code: 'P0TS1',
            details: 'week_start=2026-12-14'));
    await WorklogService(supabase: shell.server.client)
        .logWork(submissionId: 'issue-1', hours: 2);
    final result = await reconnect();
    expect(result.rejected, 1);
    expect(await sync.getPendingOperations(), isEmpty);
    final told = sync.takeUnseenRejections().single;
    expect(told.message, contains('week'));
    expect(told.reason, OperationRejection.periodLocked);
  });

  group('the page of the write is refused for this person by now', () {
    setUp(() async {
      await shell.menu.loadActive();
      expect(RouteAccess.allows('/t/deals'), isFalse);
      await sync.enqueueRpc(
          function: 'fn_crm_log_activity', params: {'p_subject': 'Call'});
    });

    test('the write still goes out: the server decides, no work is dropped',
        () async {
      shell.server.stubRpc('fn_crm_log_activity', result: 'activity-1');
      expect((await reconnect()).processed, 1);
      expect(sent('fn_crm_log_activity'), hasLength(1));
    });

    test('when the server refuses it too, the person is told once', () async {
      shell.server.stubRpc('fn_crm_log_activity',
          error: const PostgrestException(
              message: 'permission denied', code: '42501'));
      final result = await reconnect();
      expect(result.rejected, 1);
      expect(await sync.getPendingOperations(), isEmpty);
      expect(sync.takeUnseenRejections().single.reason,
          OperationRejection.denied);
      expect(sync.takeUnseenRejections(), isEmpty);
    });
  });
}
