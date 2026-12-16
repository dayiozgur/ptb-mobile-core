import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/fake_form_server.dart';
import '../../helpers/secure_storage_channel_mock.dart';
import '../../helpers/supabase_fakes.dart';
import '../../helpers/widget_test_helpers.dart';

class _MockCache extends Mock implements CacheManager {}

class _MockConfigs extends Mock implements EntityConfigService {}

class _MockOrganizations extends Mock implements OrganizationService {}

class _MockConnectivity extends Mock implements ConnectivityService {}

/// Creating a record = `form-submit` (an answer) + turning that row into a
/// record, as the web does. Before this the app stopped after the first step
/// and the record was in no list.
void main() {
  const org = '00000000-0000-4000-8000-0000000000aa';
  const otherOrg = '00000000-0000-4000-8000-0000000000bb';
  const person = '00000000-0000-4000-8000-0000000000cc';
  const request = '11111111-1111-4111-8111-111111111111';
  const project = '00000000-0000-4000-8000-0000000000dd';
  const refused = PostgrestException(
      message: 'new row violates row-level security policy', code: '42501');

  late SupabaseHarness h;
  late FakeFormServer server;
  late EntityDataService service;

  setUp(() {
    h = SupabaseHarness();
    h.stubCurrentUser(id: 'user-1');
    server = FakeFormServer(h);
    service = EntityDataService(supabase: h.client, cacheManager: _MockCache())
      ..setTenant('tenant-1');

    final configs = _MockConfigs();
    when(() => configs.getByCode(any())).thenAnswer((inv) async {
      final code = inv.positionalArguments.first as String;
      const linked = {
        'ticket': 'tickets',
        'maintenance': 'maintenances',
        'work_request': 'work_requests',
      };
      return EntityTypeConfig(
        id: code,
        code: code,
        name: code,
        isStandalone: !linked.containsKey(code),
        linkedTable: linked[code],
      );
    });
    registerFake<EntityConfigService>(configs);

    final organizations = _MockOrganizations();
    when(() => organizations.currentOrganizationId).thenReturn(org);
    registerFake<OrganizationService>(organizations);
  });

  tearDown(() => sl.reset());

  Future<Map<String, dynamic>> create(
    String type, {
    Map<String, dynamic> values = const {'title': 'Pump'},
    bool asDraft = false,
    String? requestId = request,
    String? parent,
  }) =>
      service.submitEntity(
        templateId: 't1',
        values: values,
        entityType: type,
        asDraft: asDraft,
        clientRequestId: requestId,
        parentEntityId: parent,
      );

  group('create', () {
    for (final type in [
      'lead', 'company', 'deal', 'proposal', 'task', 'project', 'arge_proje',
      'hr_advance', 'hr_expense', 'hr_asset', 'my_studio_app', //
    ]) {
      test('$type becomes a record with status and number', () async {
        await create(type);

        expect(server.rows, hasLength(1));
        final row = server.records.single;
        expect(row['entity_type'], type);
        expect(row['entity_id'], row['id']);
        expect(row['status'], 'new');
        expect(row['subject'], 'Pump');
        expect(row['code'], 'REC-0001');
      });
    }

    test('writes the columns of the web', () async {
      const values = {
        'name': 'ACME',
        'priority': 'high',
        'assignee': person,
        'due_date': '2026-12-31',
        'organization': otherOrg,
        'amount': 12.5,
      };
      await create('deal', values: values);
      expect(server.updates.single, {
        'entity_type': 'deal',
        'entity_id': 'sub-1',
        'is_standalone': true,
        'status': 'new',
        'subject': 'ACME',
        'priority': 'high',
        'assigned_to': person,
        'due_date': '2026-12-31',
        'organization_id': otherOrg,
        'metadata': values,
        'updated_by': 'user-1',
      });
    });

    test('the project is written as parent_entity_id, like the web', () async {
      await create('task', parent: project);
      expect(server.records.single['parent_entity_id'], project);
    });

    test('without a project the column is left alone', () async {
      await create('lead');
      expect(server.updates.single.containsKey('parent_entity_id'), isFalse);
    });

    test('the second step repeated keeps the project', () async {
      server.updateError = Exception('connection lost');
      late EntityNotFinished open;
      try {
        await create('task', parent: project);
        fail('expected EntityNotFinished');
      } on EntityNotFinished catch (e) {
        open = e;
      }
      server.updateError = null;
      await service.finishEntity(open.promotion);
      expect(server.records.single['parent_entity_id'], project);
    });

    test('without an organisation in the form: the active one', () async {
      await create('lead');
      expect(server.updates.single['organization_id'], org);
    });

    test('a draft becomes a draft record', () async {
      await create('lead', asDraft: true);
      expect(server.records.single['status'], 'draft');
      expect(server.records.single['code'], isNotNull);
    });

    test('a type without a first status starts as open', () async {
      server.initialStatus = null;
      await create('lead');
      expect(server.records.single['status'], 'open');
    });
  });

  group('an answer that waits for an approval', () {
    setUp(() => server.submittedStatus = 'pending_approval');

    for (final (type, first, others, want) in const [
      ('proposal', 'draft', ['pending_approval', 'approved'], 'pending_approval'),
      ('hr_expense', 'open', ['submitted', 'approved'], 'submitted'),
      ('lead', 'new', ['won'], 'new'), //
    ]) {
      test('$type becomes a record in "$want"', () async {
        server
          ..initialStatus = first
          ..otherStatuses = others;
        await create(type);
        expect(server.records.single['status'], want);
      });
    }

    test('without an approval the same type starts in its first status',
        () async {
      server
        ..submittedStatus = 'sent'
        ..initialStatus = 'draft'
        ..otherStatuses = ['pending_approval'];
      await create('proposal');
      expect(server.records.single['status'], 'draft');
    });

    test('statuses that cannot be read: not finished, then repeated', () async {
      server
        ..initialStatus = 'draft'
        ..otherStatuses = ['pending_approval']
        ..statusError = Exception('connection lost');
      late EntityNotFinished open;
      try {
        await create('proposal');
        fail('expected EntityNotFinished');
      } on EntityNotFinished catch (e) {
        open = e;
      }
      expect(server.records, isEmpty);
      server.statusError = null;
      await service.finishEntity(open.promotion);
      expect(server.records.single['status'], 'pending_approval');
    });
  });

  group('no second step', () {
    test('an edit', () async {
      await create('lead');
      server.updates.clear();
      await service.submitEntity(
        templateId: 't1',
        values: const {'title': 'Other'},
        entityType: 'lead',
        entityId: 'sub-1',
        submissionId: 'sub-1',
      );
      expect(server.updates, isEmpty);
      expect(server.bodies.last.containsKey('clientRequestId'), isFalse);
    });

    test('a form linked to another record', () async {
      await service.submitEntity(
        templateId: 't1',
        values: const {},
        entityType: 'lead',
        entityId: 'rec-9',
      );
      expect(server.updates, isEmpty);
    });

    for (final type in ['ticket', 'maintenance', 'work_request']) {
      test('$type (its record is in another table)', () async {
        await create(type);
        expect(server.updates, isEmpty);
        expect(server.codeCalls, 0);
      });
    }
  });

  group('the second step fails', () {
    Future<EntityNotFinished> failed(Future<void> Function() run) async {
      try {
        await run();
      } on EntityNotFinished catch (e) {
        return e;
      }
      fail('expected EntityNotFinished');
    }

    test('connection: "saved, but", then only the missing step is repeated',
        () async {
      server.updateError = Exception('connection lost');
      final e = await failed(() => create('lead'));
      expect(e.isRefused, isFalse);
      expect(e.message,
          'Saved. The action could not be completed. Please try again.');

      server.updateError = null;
      await service.finishEntity(e.promotion);
      expect(server.bodies, hasLength(1), reason: 'the form is not sent again');
      expect(server.rows, hasLength(1));
      expect(server.records.single['code'], 'REC-0001');
    });

    test('the whole save repeated with the same id: one record', () async {
      server.updateError = Exception('connection lost');
      await failed(() => create('lead'));
      server.updateError = null;
      await create('lead');
      expect(server.rows, hasLength(1));
      expect(server.records, hasLength(1));
    });

    test('the update arrived but its answer did not: not written again',
        () async {
      server.loseUpdateAnswer = true;
      final e = await failed(() => create('lead'));
      server.loseUpdateAnswer = false;
      // somebody moved the record on in the meantime
      server.rows['sub-1']!['status'] = 'qualified';

      await service.finishEntity(e.promotion);
      expect(server.updates, hasLength(1));
      expect(server.records.single['status'], 'qualified');
      expect(server.records.single['code'], 'REC-0001');
    });

    test('only the number failed: only the number is repeated', () async {
      server.codeError = Exception('timeout');
      final e = await failed(() => create('lead'));
      server.codeError = null;
      await service.finishEntity(e.promotion);
      expect(server.updates, hasLength(1));
      expect(server.codeCalls, 2);
      expect(server.records.single['code'], 'REC-0001');
    });

    test('a decision made meanwhile is not overwritten', () async {
      server.updateError = Exception('connection lost');
      final e = await failed(() => create('hr_expense'));
      server.updateError = null;
      server.rows['sub-1']!
        ..['status'] = 'approved'
        ..['reviewed_at'] = '2026-12-16T10:00:00Z';
      await service.finishEntity(e.promotion);
      expect(server.records.single['status'], 'approved');
    });

    test('refused (42501): "saved, but no permission"', () async {
      server.updateError = refused;
      final e = await failed(() => create('lead'));
      expect(e.isRefused, isTrue);
      expect(e.message,
          'Saved. You do not have permission to perform this action');
    });

    test('row-level security hides the row (no error, 0 rows): refused too',
        () async {
      server.updateHiddenByRls = true;
      final e = await failed(() => create('lead'));
      expect(e.isRefused, isTrue);
      expect(server.codeCalls, 0);
    });

    test('a config that cannot be read stops the save before it is written',
        () async {
      when(() => sl<EntityConfigService>().getByCode(any()))
          .thenThrow(Exception('offline'));
      await expectLater(create('lead'), throwsException);
      expect(server.rows, isEmpty);
    });
  });

  test('ClientRequestAttempt: same content same id, other content other id',
      () {
    final attempt = ClientRequestAttempt();
    final first = attempt.idFor(['t', {'a': 1}]);
    expect(attempt.idFor(['t', {'a': 1}]), first);
    expect(attempt.idFor(['t', {'a': 2}]), isNot(first));
  });

  group('offline queue', () {
    late Directory tempDir;
    late _MockConnectivity connectivity;
    late OfflineSyncService sync;

    void online(bool value) {
      when(() => connectivity.isOnline).thenReturn(value);
      when(() => connectivity.isOffline).thenReturn(!value);
    }

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('ptb_promotion_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );
      mockFlutterSecureStorageChannel();
      connectivity = _MockConnectivity();
      online(false);
      when(() => connectivity.statusStream)
          .thenAnswer((_) => const Stream<ConnectivityInfo>.empty());
      sync = OfflineSyncService(connectivityService: connectivity);
      await sync.initialize();
      await sync.clearAllOperations();
      sync.registerHandler(kEntitySubmitOpType, service.replaySubmit);
      registerFake<ConnectivityService>(connectivity);
      registerFake<OfflineSyncService>(sync);
    });

    tearDown(() async {
      await sync.dispose();
      await Hive.close();
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    test('a record saved offline becomes a record when it is sent', () async {
      expect((await create('lead'))['queued'], isTrue);
      // pressed twice: one write waits
      await create('lead');
      expect(await sync.getPendingOperations(), hasLength(1));
      // the organisation is the one that was active when it was saved
      when(() => sl<OrganizationService>().currentOrganizationId)
          .thenReturn(otherOrg);

      online(true);
      expect((await sync.syncPendingOperations()).processed, 1);
      expect(server.records.single['organization_id'], org);
      expect(server.records.single['code'], 'REC-0001');
      expect(await sync.getPendingOperations(), isEmpty);
    });

    test('a task saved offline keeps its project when it is sent', () async {
      expect((await create('task', parent: project))['queued'], isTrue);
      online(true);
      expect((await sync.syncPendingOperations()).processed, 1);
      expect(server.records.single['parent_entity_id'], project);
    });

    test('the second step fails once: repeated, one record', () async {
      await create('lead');
      online(true);
      server.updateError = Exception('connection lost');
      expect((await sync.syncPendingOperations()).failed, 1);
      expect(await sync.getPendingOperations(), hasLength(1));
      expect(server.records, isEmpty);

      server.updateError = null;
      expect((await sync.syncPendingOperations()).processed, 1);
      expect(server.bodies, hasLength(2));
      expect(server.rows, hasLength(1));
      expect(server.records, hasLength(1));
      expect(await sync.getPendingOperations(), isEmpty);
    });

    test('the second step is refused: final, one notice', () async {
      await create('lead');
      online(true);
      server.updateError = refused;
      expect((await sync.syncPendingOperations()).rejected, 1);
      expect(await sync.getPendingOperations(), isEmpty);
      expect(sync.takeUnseenRejections().single.reason,
          OperationRejection.denied);
    });
  });
}
