import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

import '../../helpers/mem_cache.dart';
import '../../helpers/offline_queue_harness.dart';
import '../../helpers/supabase_fakes.dart';
import 'fixflow_test_utils.dart';

/// The checklist of a maintenance: the form function stores it once, bound to
/// the job, also when it was filled in without a connection.
void main() {
  late SupabaseHarness server;
  late OfflineQueueHarness phone;
  late FixflowJobWrites writes;
  const noNetwork = SocketException('gone');
  const saved = {
    'success': true,
    'data': {'submissionId': 's1', 'status': 'submitted'},
  };

  /// What is stored for the job already (null = nothing).
  void stored(Map<String, dynamic>? row) =>
      server.stubFrom('form_submissions', result: [if (row != null) row]);

  setUp(() async {
    await sl.reset();
    server = SupabaseHarness();
    server.stubFrom('form_field_values', result: const <Map<String, dynamic>>[]);
    stored(null);
    server.stubFunction('form-submit', data: saved);
    sl.registerSingleton<EntityDataService>(
        EntityDataService(supabase: server.client, cacheManager: MemCache()));
    phone = OfflineQueueHarness();
    await phone.setUp(
      as: const QueueOwner('me', 't1'),
      handlers: (sync) {
        writes = FixflowJobWrites(
            queue: sync, isOffline: () => phone.connectivity.isOffline);
        sync.registerHandler(kFixflowFormOpType, (op) => writes.replay(op));
      },
    );
  });
  tearDown(() async {
    await phone.tearDown();
    await sl.reset();
  });

  Future<bool> fill() => writes.fillForm(
        entityType: 'maintenance',
        id: 'm1',
        templateId: 'form-1',
        values: const {'belt': 'ok', 'pressure': 2.5},
        typed: 'Belt: ok',
        code: 'MNT-7',
      );

  List<Map<String, dynamic>> sent() => [
        for (final body in verify(() => server.functions
                .invoke('form-submit', body: captureAny(named: 'body')))
            .captured)
          Map<String, dynamic>.from(body as Map),
      ];

  test('is stored bound to the job, with an id of its own', () async {
    phone.online = true;
    expect(await fill(), isFalse);
    final body = sent().single;
    expect(body['templateId'], 'form-1');
    expect(body['entityType'], 'maintenance');
    expect(body['entityId'], 'm1');
    expect(body['submissionId'], isNull);
    expect(body['action'], 'submit');
    expect(body['values'], {'belt': 'ok', 'pressure': 2.5});
    expect(body['clientRequestId'], isA<String>());
  });

  test('without a connection: kept, then stored once', () async {
    expect(await fill(), isTrue);
    expect((await writes.waiting('maintenance', 'm1')).single.typed,
        'Belt: ok');
    await phone.restart();
    expect((await phone.reconnect()).processed, 1);
    expect(await writes.waiting('maintenance', 'm1'), isEmpty);
    final body = sent().single;
    expect(body['entityId'], 'm1');
    expect(body['values'], {'belt': 'ok', 'pressure': 2.5});
  });

  test('stored, but the answer was lost: the same id goes again', () async {
    phone.online = true;
    server.stubFunction('form-submit', error: noNetwork);
    expect(await fill(), isTrue);
    final first = sent().single['clientRequestId'];
    // The first attempt did reach the server.
    stored({'id': 's1', 'client_request_id': first});
    server.stubFunction('form-submit', data: saved);
    await phone.reconnect();
    await phone.drained();
    expect(sent().single['clientRequestId'], first);
    expect(phone.sync.takeUnseenRejections(), isEmpty);
  });

  group('somebody else has filled it in', () {
    test('while this phone had no connection: told once, theirs stays',
        () async {
      expect(await fill(), isTrue);
      stored({'id': 's9', 'client_request_id': 'another'});
      final told = phone.sync.operationRejectedStream.first;
      await phone.reconnect();
      final rejected = await told;
      expect(rejected.reason, OperationRejection.conflict);
      expect(rejected.messageKey, 'fixflow.mobile.checklist_taken');
      expect(rejected.params, {'code': 'MNT-7'});
      expect(rejected.operation.typed, 'Belt: ok');
      verifyNever(() => server.functions
          .invoke('form-submit', body: any(named: 'body')));
      expect(await phone.sync.pendingCount, 0);
    });

    test('while the form was open: refused', () async {
      phone.online = true;
      stored({'id': 's9', 'client_request_id': null}); // filled in on the web
      await expectLater(fill(), throwsA(isA<OfflineWriteRejected>()));
      verifyNever(() => server.functions
          .invoke('form-submit', body: any(named: 'body')));
    });
  });

  test('values the server refuses are thrown at once, and told later',
      () async {
    const refused = {
      'success': true,
      'data': {
        'valid': false,
        'errors': {
          'pressure': ['At most 2'],
        },
      },
    };
    server.stubFunction('form-submit', data: refused);
    phone.online = true;
    await expectLater(fill(), throwsA(isA<FormSubmitRefused>()));
    phone.online = false;
    expect(await fill(), isTrue);
    final told = phone.sync.operationRejectedStream.first;
    await phone.reconnect();
    expect((await told).reason, OperationRejection.invalid);
    expect(await phone.sync.pendingCount, 0);
  });

  test('a server that is busy with it is asked again later', () async {
    expect(await fill(), isTrue);
    server.stubFunction('form-submit',
        error: const FunctionException(status: 409, details: {
          'error': {'code': 'ERR_REQUEST_IN_PROGRESS'},
        }));
    await phone.reconnect();
    expect(await phone.sync.pendingCount, 1);
  });

  test('the stored answer: the newest, its values from both places', () async {
    stored({
      'id': 's1',
      'form_template_id': 'form-1',
      'client_request_id': 'r1',
      'submitted_at': '2026-12-25T10:00:00Z',
      'metadata': {'belt': 'old', 'note': 'n', 'empty': null},
    });
    server.stubFrom('form_field_values', result: [
      {
        'value_text': 'ok',
        'form_field': {'code': 'belt', 'field_type': 'text'},
      },
    ]);
    final answer =
        (await sl<EntityDataService>().formAnswerOf('maintenance', 'm1'))!;
    expect(answer.templateId, 'form-1');
    expect(answer.requestId, 'r1');
    expect(answer.at, DateTime.utc(2026, 12, 25, 10));
    expect(answer.values, {'belt': 'ok', 'note': 'n'});
    expect(hasEq(server, 'form_submissions', 'entity_type', 'maintenance'),
        isTrue);
    expect(hasEq(server, 'form_submissions', 'entity_id', 'm1'), isTrue);
    expect(hasEq(server, 'form_submissions', 'active', true), isTrue);
    expect(hasEq(server, 'form_field_values', 'form_submission_id', 's1'),
        isTrue);

    stored(null);
    expect(await sl<EntityDataService>().formAnswerOf('maintenance', 'm1'),
        isNull);
  });

  test('the form itself is there without a connection', () async {
    final cache = MemCache();
    final forms =
        FormTemplateService(supabase: server.client, cacheManager: cache);
    server.stubFrom('form_templates', result: {
      'id': 'form-1',
      'code': 'c',
      'name': '[AI-TEST] yearly check',
      'form_sections': const [],
    });
    await forms.getById('form-1');
    cache.entries.remove('form_template_form-1'); // its ten minutes are over
    server.stubFrom('form_templates', error: noNetwork);
    expect((await forms.getById('form-1'))!.name, '[AI-TEST] yearly check');
    await expectLater(
        forms.getById('form-2'), throwsA(isA<SocketException>()));
  });
}
