import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'dart:io';

import 'package:flutter/services.dart';

import '../../helpers/secure_storage_channel_mock.dart';

class _MockConnectivity extends Mock implements ConnectivityService {}

/// The check behind the assistant's entry point (does the tenant have an AI
/// allowance — `fn_ai_credit_status`), the entry button it gates, and the
/// queue's visible "pending" indicator.
void main() {
  group('AiAccessService', () {
    late Object? answer;
    late int calls;
    late String? tenant;
    late DateTime now;

    AiAccessService service() => AiAccessService(
          fetchStatus: (t) async {
            calls++;
            final a = answer;
            if (a is Exception) throw a;
            return a;
          },
          tenantId: () => tenant,
          userId: () => 'person-x',
          clock: () => now,
        );

    setUp(() {
      answer = {'monthly_allowance': 200, 'topup_balance': 0};
      calls = 0;
      tenant = 'tenant-x';
      now = DateTime.utc(2026, 12, 3, 9);
    });

    test('open with a monthly allowance or purchased credits', () async {
      expect(await service().isOpen(), isTrue);
      answer = {'monthly_allowance': 0, 'topup_balance': 500};
      expect(await service().isOpen(), isTrue);
    });

    test('closed: no allowance, unknown answer, error, no tenant', () async {
      answer = {'monthly_allowance': 0, 'topup_balance': 0};
      expect(await service().isOpen(), isFalse);
      answer = {'something': 'else'};
      expect(await service().isOpen(), isFalse);
      answer = null;
      expect(await service().isOpen(), isFalse);
      answer = Exception('not authorized');
      expect(await service().isOpen(), isFalse);
      tenant = null;
      answer = {'monthly_allowance': 200};
      calls = 0;
      expect(await service().isOpen(), isFalse);
      expect(calls, 0); // nothing is asked without a tenant
    });

    test('an answer is kept 5 minutes per tenant + person; an error is not kept',
        () async {
      final s = service();
      expect(s.known, isNull);
      expect(await s.isOpen(), isTrue);
      expect(s.known, isTrue);
      expect(await s.isOpen(), isTrue);
      expect(calls, 1);

      tenant = 'tenant-y'; // another tenant never reuses the answer
      expect(s.known, isNull);
      answer = Exception('down');
      expect(await s.isOpen(), isFalse);
      answer = {'monthly_allowance': 0};
      expect(await s.isOpen(), isFalse); // asked again: the error was not kept
      expect(calls, 3);

      tenant = 'tenant-x';
      now = now.add(const Duration(minutes: 6));
      expect(s.known, isNull); // expired
    });

    test('too slow counts as closed', () async {
      final s = AiAccessService(
        fetchStatus: (_) => Future.delayed(
            const Duration(milliseconds: 200), () => {'monthly_allowance': 9}),
        tenantId: () => 'tenant-x',
        timeout: const Duration(milliseconds: 20),
      );
      expect(await s.isOpen(), isFalse);
    });
  });

  group('AiAssistantEntryButton', () {
    setUp(() => sl.reset());

    Future<void> pump(WidgetTester tester, AiAccessService? access,
        {VoidCallback? onOpen}) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: [
            AiAssistantEntryButton(access: access, onOpen: onOpen),
          ]),
        ),
      ));
      await tester.pumpAndSettle();
    }

    AiAccessService access(Object? answer) => AiAccessService(
          fetchStatus: (_) async {
            if (answer is Exception) throw answer;
            return answer;
          },
          tenantId: () => 'tenant-x',
        );

    testWidgets('entitled → shown and opens the assistant', (tester) async {
      var opened = 0;
      await pump(tester, access({'monthly_allowance': 200}),
          onOpen: () => opened++);
      expect(find.byKey(const Key('ai_assistant_entry')), findsOneWidget);
      await tester.tap(find.byKey(const Key('ai_assistant_entry')));
      expect(opened, 1);
    });

    testWidgets('not entitled / error / no service → nothing is drawn',
        (tester) async {
      await pump(tester, access({'monthly_allowance': 0, 'topup_balance': 0}));
      expect(find.byKey(const Key('ai_assistant_entry')), findsNothing);
      await pump(tester, access(Exception('down')));
      expect(find.byKey(const Key('ai_assistant_entry')), findsNothing);
      await pump(tester, null); // locator empty
      expect(find.byKey(const Key('ai_assistant_entry')), findsNothing);
    });
  });

  group('OfflinePendingIndicator', () {
    late Directory tempDir;
    late OfflineSyncService sync;
    late _MockConnectivity connectivity;

    setUp(() async {
      await sl.reset();
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('ptb_pending_ind_test');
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
    });

    tearDown(() async {
      await sync.dispose();
      await Hive.close();
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    testWidgets('hidden while nothing waits; shows the count; lists what waits',
        (tester) async {
      await tester.runAsync(() async {
        await sync.initialize();
        await sync.clearAllOperations();
      });
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: [OfflinePendingIndicator(sync: sync)]),
        ),
      ));
      expect(find.byKey(const Key('offline_pending_indicator')), findsNothing);

      await tester.runAsync(() => sync.addOperation(
            type: PendingOperationType.update,
            entityType: kFixflowTransitionOpType,
            entityId: 'tk1',
            data: {'label': 'TKT-0007', 'toStatus': 'in_progress'},
          ));
      await tester.pump();
      expect(find.byKey(const Key('offline_pending_indicator')), findsOneWidget);
      expect(find.text('1'), findsOneWidget);

      await tester.tap(find.byKey(const Key('offline_pending_indicator')));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('Waiting to be sent'), findsOneWidget);
      expect(find.text('Status change · TKT-0007'), findsOneWidget);
      expect(find.text('Waiting for a connection.'), findsOneWidget);
    });
  });
}
