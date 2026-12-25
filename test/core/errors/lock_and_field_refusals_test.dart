import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/secure_storage_channel_mock.dart';
import '../../helpers/supabase_fakes.dart';

class _MockCache extends Mock implements CacheManager {}

class _MockConnectivity extends Mock implements ConnectivityService {}

/// Field-level permissions and status lock (server 2026-12-04, goes live with
/// the web lane `lowcode-perm-lock`):
///  * direct `form_submissions` writes can fail with Postgres 42501, message
///    prefix `record_locked:` or `field_write_forbidden: <codes>`;
///  * `form-submit` answers 409 ERR_RECORD_LOCKED / 403 ERR_FIELD_FORBIDDEN.
/// Both are calm states: translated one-liner, never a retry loop.
void main() {
  const lockedPg = PostgrestException(
      message: 'record_locked: 8e0c is in locked status closed', code: '42501');
  const fieldPg = PostgrestException(
      message: 'field_write_forbidden: salary, notes', code: '42501');
  const plainPg = PostgrestException(
      message: 'new row violates row-level security policy', code: '42501');

  FunctionException ef(int status, String code, {Map<String, dynamic>? extra}) =>
      FunctionException(status: status, details: {
        'success': false,
        'error': {'code': code, 'message': code, ...?extra},
      });

  group('AccessErrors.refusalOf', () {
    test('Postgres 42501 by message prefix', () {
      expect(AccessErrors.refusalOf(lockedPg), AccessRefusal.recordLocked);
      expect(AccessErrors.refusalOf(fieldPg), AccessRefusal.fieldForbidden);
      expect(AccessErrors.refusalOf(plainPg), AccessRefusal.denied);
    });

    test('form-submit: 409 ERR_RECORD_LOCKED, 403 ERR_FIELD_FORBIDDEN', () {
      expect(AccessErrors.refusalOf(ef(409, 'ERR_RECORD_LOCKED')),
          AccessRefusal.recordLocked);
      expect(AccessErrors.refusalOf(ef(403, 'ERR_FIELD_FORBIDDEN')),
          AccessRefusal.fieldForbidden);
      expect(AccessErrors.refusalOf(ef(403, 'ERR_FORBIDDEN')),
          AccessRefusal.denied);
    });

    test('the same codes are found by the message text of a flat body', () {
      expect(
          AccessErrors.refusalOf(const FunctionException(
              status: 409, details: 'record_locked: the record is in a locked status')),
          AccessRefusal.recordLocked);
      expect(
          AccessErrors.refusalOf(const FunctionException(
              status: 403,
              details: {'message': 'field_write_forbidden: a'})),
          AccessRefusal.fieldForbidden);
    });

    test('not refusals: in-progress / conflict 409, 401, 500, timeouts', () {
      expect(AccessErrors.refusalOf(ef(409, 'ERR_REQUEST_IN_PROGRESS')),
          AccessRefusal.none);
      expect(AccessErrors.refusalOf(ef(409, 'ERR_CONFLICT')),
          AccessRefusal.none);
      expect(AccessErrors.refusalOf(ef(401, 'ERR_UNAUTHORIZED')),
          AccessRefusal.none);
      expect(AccessErrors.refusalOf(ef(500, 'ERR_INTERNAL')),
          AccessRefusal.none);
      expect(
          AccessErrors.refusalOf(
              const PostgrestException(message: 'timeout', code: '57014')),
          AccessRefusal.none);
      expect(AccessErrors.refusalOf(Exception('x')), AccessRefusal.none);
      expect(AccessErrors.refusalOf(null), AccessRefusal.none);
    });

    test('isDenied covers all three (existing denied branches keep working)',
        () {
      expect(AccessErrors.isDenied(lockedPg), isTrue);
      expect(AccessErrors.isDenied(fieldPg), isTrue);
      expect(AccessErrors.isDenied(ef(409, 'ERR_RECORD_LOCKED')), isTrue);
      expect(AccessErrors.isDenied(ef(409, 'ERR_REQUEST_IN_PROGRESS')), isFalse);
    });

    test('forbiddenFields: from the message and from a body list', () {
      expect(AccessErrors.forbiddenFields(fieldPg), ['salary', 'notes']);
      expect(
          AccessErrors.forbiddenFields(
              ef(403, 'ERR_FIELD_FORBIDDEN', extra: {'fields': ['a', 'b']})),
          ['a', 'b']);
      expect(AccessErrors.forbiddenFields(lockedPg), isEmpty);
    });

    test('three different calm texts, never the raw exception', () {
      final locked = AccessErrors.actionMessage(lockedPg, fallback: 'failed');
      final field = AccessErrors.actionMessage(fieldPg, fallback: 'failed');
      final denied = AccessErrors.actionMessage(plainPg, fallback: 'failed');
      expect({locked, field, denied}, hasLength(3));
      for (final t in [locked, field, denied]) {
        expect(t, isNot('failed'));
        expect(t, isNot(contains('record_locked')));
        expect(t, isNot(contains('salary')));
      }
      expect(AccessErrors.actionMessage(Exception('x'), fallback: 'failed'),
          'failed');
    });
  });

  group('WriteOutcome (direct form_submissions writes)', () {
    late SupabaseHarness h;
    late EntityDataService service;
    setUp(() {
      h = SupabaseHarness();
      service = EntityDataService(supabase: h.client, cacheManager: _MockCache());
    });

    for (final c in <(String, Object)>[
      ('record_locked 42501', lockedPg),
      ('field_write_forbidden 42501', fieldPg),
    ]) {
      test('${c.$1} → WriteOutcome.denied (not failed, not thrown)', () async {
        h.stubFrom('form_submissions', error: c.$2);
        expect(await service.updateStoryPoints(entityId: 's1', points: 3),
            WriteOutcome.denied);
      });
    }

    test('WriteOutcome.fromError', () {
      expect(WriteOutcome.fromError(lockedPg), WriteOutcome.denied);
      expect(WriteOutcome.fromError(ef(409, 'ERR_RECORD_LOCKED')),
          WriteOutcome.denied);
      expect(WriteOutcome.fromError(Exception('db down')), WriteOutcome.failed);
    });
  });

  group('dynamic form submit (form-submit)', () {
    late SupabaseHarness h;
    late EntityDataService service;
    setUp(() {
      h = SupabaseHarness();
      service = EntityDataService(supabase: h.client, cacheManager: _MockCache());
    });

    for (final c in <(int, String, AccessRefusal)>[
      (409, 'ERR_RECORD_LOCKED', AccessRefusal.recordLocked),
      (403, 'ERR_FIELD_FORBIDDEN', AccessRefusal.fieldForbidden),
    ]) {
      test('${c.$1} ${c.$2} reaches the screen as a calm refusal', () async {
        h.stubFunction('form-submit', error: ef(c.$1, c.$2));
        Object? caught;
        try {
          await service.submitEntity(
              templateId: 't-1', values: const {}, entityType: 'lead');
        } catch (e) {
          caught = e;
        }
        expect(caught, isNotNull);
        expect(AccessErrors.refusalOf(caught), c.$3);
        expect(AccessErrors.actionMessage(caught, fallback: 'failed'),
            isNot('failed'));
      });
    }
  });

  group('offline replay: refused for good, dropped with a notice', () {
    late SupabaseHarness h;
    late EntityDataService service;
    setUp(() {
      h = SupabaseHarness();
      service = EntityDataService(supabase: h.client, cacheManager: _MockCache());
    });

    PendingOperation queued() => PendingOperation(
          id: 'op-9',
          type: PendingOperationType.create,
          entityType: kEntitySubmitOpType,
          data: const {
            'templateId': 'tpl-1',
            'values': {'a': 1},
            'entityType': 'lead',
            'entityId': null,
            'submissionId': null,
            'asDraft': false,
          },
          createdAt: DateTime.utc(2026, 12, 4),
          idempotencyKey: '00000000-0000-4000-8000-000000000001',
        );

    test('409 ERR_RECORD_LOCKED → OfflineWriteRejected(denied, record_locked)',
        () async {
      h.stubFunction('form-submit', error: ef(409, 'ERR_RECORD_LOCKED'));
      await expectLater(
        service.replaySubmit(queued()),
        throwsA(isA<OfflineWriteRejected>()
            .having((e) => e.reason, 'reason', OperationRejection.denied)
            .having((e) => e.messageKey, 'key',
                'offline.rejected.record_locked')),
      );
    });

    test('403 ERR_FIELD_FORBIDDEN → OfflineWriteRejected(field_forbidden)',
        () async {
      h.stubFunction('form-submit', error: ef(403, 'ERR_FIELD_FORBIDDEN'));
      await expectLater(
        service.replaySubmit(queued()),
        throwsA(isA<OfflineWriteRejected>()
            .having((e) => e.reason, 'reason', OperationRejection.denied)
            .having((e) => e.messageKey, 'key',
                'offline.rejected.field_forbidden')),
      );
    });

    test('plain 403 ERR_FORBIDDEN is left to the queue (denied, final)',
        () async {
      h.stubFunction('form-submit', error: ef(403, 'ERR_FORBIDDEN'));
      await expectLater(
        service.replaySubmit(queued()),
        throwsA(isA<FunctionException>()),
      );
    });

    test('404 ERR_NOT_FOUND (gone, or no longer yours) is final', () async {
      h.stubFunction('form-submit', error: ef(404, 'ERR_NOT_FOUND'));
      await expectLater(
        service.replaySubmit(queued()),
        throwsA(isA<OfflineWriteRejected>()
            .having((e) => e.reason, 'reason', OperationRejection.invalid)),
      );
    });

    test('in-progress 409 and 500 are still retried (thrown as is)', () async {
      for (final r in [
        ef(409, 'ERR_REQUEST_IN_PROGRESS'),
        ef(500, 'ERR_INTERNAL'),
        ef(503, 'ERR_MIGRATION_MISSING'), // the server is being updated
        ef(404, 'NOT_FOUND'), // the function itself is not there
      ]) {
        h.stubFunction('form-submit', error: r);
        await expectLater(
            service.replaySubmit(queued()), throwsA(isA<FunctionException>()));
      }
    });
  });

  group('offline queue: one attempt, removed, one notice', () {
    late Directory tempDir;
    late _MockConnectivity connectivity;
    late OfflineSyncService sync;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('ptb_lock_refusal_test');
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

    final refusals = <(String, Object, String)>[
      ('form-submit 409 record locked', ef(409, 'ERR_RECORD_LOCKED'),
          'offline.rejected.record_locked'),
      ('form-submit 403 field forbidden', ef(403, 'ERR_FIELD_FORBIDDEN'),
          'offline.rejected.field_forbidden'),
      ('form-submit 403 forbidden', ef(403, 'ERR_FORBIDDEN'), 'denied'),
      ('direct write 42501 record_locked', lockedPg,
          'offline.rejected.record_locked'),
      ('direct write 42501 field_write_forbidden', fieldPg,
          'offline.rejected.field_forbidden'),
      ('direct write 42501 plain', plainPg, 'denied'),
    ];

    for (final c in refusals) {
      test(c.$1, () async {
        await sync.addOperation(
          type: PendingOperationType.create,
          entityType: kEntitySubmitOpType,
          data: {
            'templateId': 't',
            'values': <String, dynamic>{},
            'entityType': 'lead',
          },
        );
        var calls = 0;
        final e = c.$2;
        final h = SupabaseHarness();
        final service =
            EntityDataService(supabase: h.client, cacheManager: _MockCache());
        if (e is FunctionException) h.stubFunction('form-submit', error: e);
        // form-submit refusals go through the REAL replay handler; direct
        // write refusals are thrown by the handler itself (like the other
        // handlers of the queue).
        sync.registerHandler(kEntitySubmitOpType, (op) async {
          calls++;
          if (e is FunctionException) return service.replaySubmit(op);
          throw e;
        });
        when(() => connectivity.isOnline).thenReturn(true);

        final first = await sync.syncPendingOperations();
        final second = await sync.syncPendingOperations();

        expect(calls, 1, reason: 'never retried');
        expect(first.rejected, 1);
        expect(second.processed + second.failed + second.rejected, 0);
        expect(await sync.getPendingOperations(), isEmpty);
        expect(await sync.getDeadLetteredOperations(), isEmpty);
        final unseen = sync.takeUnseenRejections();
        expect(unseen, hasLength(1), reason: 'one notice');
        expect(unseen.single.reason, OperationRejection.denied);
        expect(unseen.single.messageKey,
            c.$3 == 'denied' ? isNull : c.$3);
        expect(unseen.single.message, isNotEmpty);
        expect(sync.takeUnseenRejections(), isEmpty);
      });
    }
  });
}
