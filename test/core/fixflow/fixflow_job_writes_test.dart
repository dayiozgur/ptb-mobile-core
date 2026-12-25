import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart' hide StorageException;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/offline_queue_harness.dart';
import '../../helpers/supabase_fakes.dart';
import 'fixflow_test_utils.dart';

class _MockFiles extends Mock implements FileStorageService {}

/// A day of a technician without a connection: labour, a part and a photo are
/// kept, stored once and in their order, and say when the work was done.
void main() {
  late SupabaseHarness server;
  late OfflineQueueHarness phone;
  late _MockFiles files;
  late FixflowJobWrites writes;
  const noNetwork = SocketException('gone');

  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(StorageCategory.document);
    registerFallbackValue(StorageAccessLevel.private);
  });

  setUp(() async {
    AppClock.setZone('Europe/Istanbul');
    server = SupabaseHarness();
    for (final table in [
      'worklogs',
      'fixflow_work_order_lines',
      'attachments',
    ]) {
      server.stubFrom(table, result: {
        'id': 'x',
        'work_order_id': 'w1',
        'line_type': 'part',
        'description': 'd',
        'quantity': 1,
        'unit_price': 0,
      });
    }
    server.stubFrom('staffs', result: [
      {'id': 'staff-me'},
    ]);
    files = _MockFiles();
    final session = FixflowSession.fixed(
        userId: 'me', tenantId: 't1', organizationId: 'o1');
    phone = OfflineQueueHarness();
    await phone.setUp(
      as: const QueueOwner('me', 't1'),
      handlers: (sync) {
        writes = FixflowJobWrites(
          tickets: FixflowTicketService(
              supabase: server.client, session: session, storage: files),
          workOrders: FixflowWorkOrderService(
              supabase: server.client, session: session),
          queue: sync,
          isOffline: () => phone.connectivity.isOffline,
        );
        for (final kind in [
          kFixflowWorklogOpType,
          kFixflowLineOpType,
          kFixflowPhotoOpType,
        ]) {
          sync.registerHandler(kind, (op) => writes.replay(op));
        }
      },
    );
  });
  tearDown(() => phone.tearDown());

  void uploads(UploadResult Function() answer) => when(() => files.uploadBytes(
        bytes: any(named: 'bytes'),
        fileName: any(named: 'fileName'),
        category: any(named: 'category'),
        access: any(named: 'access'),
        contentType: any(named: 'contentType'),
        tenantId: any(named: 'tenantId'),
        organizationId: any(named: 'organizationId'),
        entityType: any(named: 'entityType'),
        entityId: any(named: 'entityId'),
      )).thenAnswer((_) async => answer());

  Future<bool> labour({DateTime? day, String text = '[AI-TEST] motor'}) =>
      writes.logWork(
          entityType: 'ticket',
          id: 'tk1',
          minutes: 45,
          day: day,
          description: text,
          code: 'TKT-7');

  const part = FixflowWorkOrderLineInput(
      lineType: 'part',
      description: '[AI-TEST] filter',
      quantity: 2,
      unitPrice: 0);

  /// The rows that reached a table, in the order they were sent.
  List<Map<String, dynamic>> rows(String table) => [
        for (final c in callsNamed(server, table, 'insert'))
          Map<String, dynamic>.from(c.first as Map),
      ];

  group('labour', () {
    test('entered on the 25th, sent on the 27th: it is work of the 25th',
        () async {
      expect(await labour(day: DateTime(2026, 12, 25)), isTrue);
      expect(rows('worklogs'), isEmpty);
      final op = (await writes.waiting('ticket', 'tk1')).single;

      phone.now = phone.now.add(const Duration(days: 2));
      await phone.restart(); // the app was closed meanwhile
      expect((await phone.reconnect()).processed, 1);

      final row = rows('worklogs').single;
      expect(row['work_date'], '2026-12-25');
      expect(row['time_spent'], 45);
      expect(row['description'], '[AI-TEST] motor');
      expect(row['created_at'], op.createdAt.toUtc().toIso8601String());
      expect(row['id'], op.clientRequestId);
    });

    test('without a day: today in the zone of the workspace', () async {
      phone.online = true;
      expect(await labour(), isFalse);
      expect(rows('worklogs').single['work_date'],
          AppClock.ymd(DateTime.parse(
              rows('worklogs').single['created_at'] as String)));
    });

    test('stored, but the answer was lost: the row is there once', () async {
      phone.online = true;
      server.stubFrom('worklogs', error: noNetwork);
      expect(await labour(), isTrue);
      final first = rows('worklogs').single['id'];
      server.stubFrom('worklogs',
          error: const PostgrestException(
              message: 'duplicate key value violates "worklogs_pkey"',
              code: '23505'));
      // The second attempt meets the row; the read of it answers nothing.
      await phone.sync.syncPendingOperations();
      await phone.drained();
      expect(rows('worklogs').single['id'], first);
      expect(phone.sync.takeUnseenRejections(), isEmpty,
          reason: 'it is stored, nobody has to be told of a refusal');
    });
  });

  group('order', () {
    test('labour, part and photo go out as they were written', () async {
      uploads(() => UploadResult.success(path: 'p/1.jpg'));
      // Looked for first (not there), then written.
      final answers = <Object?>[
        null,
        {'id': 'a1', 'filename': '1.jpg', 'file_path': 'p/1.jpg'},
      ];
      when(() => server.client.from('attachments')).thenAnswer((_) =>
          server.queryByTable['attachments'] =
              FakeQueryBuilder(result: answers.removeAt(0)));
      await labour();
      await writes.addLine(
          entityType: 'ticket', id: 'tk1', line: part, workOrderId: 'w1');
      expect(
          await writes.addPhoto(
              entityType: 'ticket',
              id: 'tk1',
              bytes: Uint8List.fromList([1, 2]),
              fileName: 'a.jpg',
              mimeType: 'image/jpeg'),
          isTrue);
      expect([
        for (final op in await writes.waiting('ticket', 'tk1')) op.entityType,
      ], [
        kFixflowWorklogOpType,
        kFixflowLineOpType,
        kFixflowPhotoOpType,
      ]);
      final photo = (await writes.waiting('ticket', 'tk1')).last;
      final order = <String>[];
      final sub = phone.sync.operationCompletedStream
          .listen((op) => order.add(op.entityType));
      expect((await phone.reconnect()).failed, 0);
      await pumpEventQueue();
      await sub.cancel();
      expect(order, [
        kFixflowWorklogOpType,
        kFixflowLineOpType,
        kFixflowPhotoOpType,
      ]);
      final row = rows('attachments').single;
      expect(row['id'], photo.clientRequestId);
      expect(row['created_at'], photo.createdAt.toUtc().toIso8601String());
      expect(row['entity_type'], 'ticket');
    });
  });

  group('parts and labour on the sheet', () {
    test('no sheet yet: it is opened when the line is stored', () async {
      server.stubFrom('fixflow_work_orders', result: {
        'id': 'w9',
        'maintenance_id': 'm1',
        'currency': 'TRY',
        'status': 'open',
      });
      await writes.addLine(entityType: 'maintenance', id: 'm1', line: part);
      expect((await phone.reconnect()).processed, 1);
      expect(
          hasEq(server, 'fixflow_work_orders', 'maintenance_id', 'm1'), isTrue);
      final row = rows('fixflow_work_order_lines').single;
      expect(row['work_order_id'], 'w9');
      expect(row.containsKey('technician_staff_id'), isFalse); // a part
    });

    test('a labour line: whose work it is, and on which day', () async {
      phone.online = true;
      await writes.addLine(
          entityType: 'ticket',
          id: 'tk1',
          workOrderId: 'w1',
          line: FixflowWorkOrderLineInput.labour(
              description: '[AI-TEST] fix',
              minutes: 90,
              hourlyRate: 0,
              performedOn: '2026-12-24'));
      final row = rows('fixflow_work_order_lines').single;
      expect(row['worked_minutes'], 90);
      expect(row['quantity'], 1.5);
      expect(row['unit_unece'], 'HUR');
      expect(row['performed_on'], '2026-12-24');
      expect(row['technician_staff_id'], 'staff-me');
    });

    test('locked meanwhile: told once, with what was typed', () async {
      await writes.addLine(
          entityType: 'ticket',
          id: 'tk1',
          line: part,
          workOrderId: 'w1',
          code: 'TKT-7');
      server.stubFrom('fixflow_work_order_lines',
          error: const PostgrestException(
              message: 'violates row-level security policy', code: '42501'));
      final result = await phone.reconnect();
      expect(result.rejected, 1);
      final told = phone.sync.takeUnseenRejections().single;
      expect(told.reason, OperationRejection.denied);
      expect(told.message, contains('TKT-7'));
      expect(told.message, contains('locked'));
      expect(told.typed, contains('[AI-TEST] filter'));
      expect(await phone.sync.pendingCount, 0);
    });
  });

  group('photo', () {
    test('kept with its bytes, uploaded and written once', () async {
      server.stubFrom('attachments', result: null);
      Uint8List? sent;
      when(() => files.uploadBytes(
            bytes: any(named: 'bytes'),
            fileName: 'a.jpg',
            category: StorageCategory.document,
            access: StorageAccessLevel.private,
            contentType: 'image/jpeg',
            tenantId: 't1',
            organizationId: 'o1',
            entityType: 'ticket',
            entityId: 'tk1',
          )).thenAnswer((i) async {
        sent = i.namedArguments[#bytes] as Uint8List;
        return UploadResult.failure('x', cause: noNetwork);
      });
      await writes.addPhoto(
          entityType: 'ticket',
          id: 'tk1',
          bytes: Uint8List.fromList([7, 8, 9]),
          fileName: 'a.jpg',
          mimeType: 'image/jpeg');
      final op = (await writes.waiting('ticket', 'tk1')).single;
      await phone.restart();
      await phone.reconnect();
      expect(sent, [7, 8, 9]);
      expect(await phone.sync.pendingCount, 1); // lost on the way: still there
      expect(await HeldWrites.fileOf(op), isNotNull);

      // Stored by an attempt whose answer was lost: no second upload.
      sent = null;
      server.stubFrom('attachments', result: {
        'id': op.clientRequestId,
        'filename': 'a.jpg',
        'file_path': 'p/a.jpg',
      });
      await phone.sync.syncPendingOperations();
      expect(sent, isNull);
      expect(await phone.sync.pendingCount, 0);
      expect(await HeldWrites.fileOf(op), isNull);
    });
  });

  test('another job does not wait behind this one', () async {
    await labour();
    await writes.logWork(entityType: 'ticket', id: 'tk2', minutes: 5);
    expect(await writes.waiting('ticket', 'tk1'), hasLength(1));
    expect(await writes.waiting('maintenance', 'tk1'), isEmpty);
  });
}
