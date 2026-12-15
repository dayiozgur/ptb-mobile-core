import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../helpers/supabase_fakes.dart';

/// MB-03: field-level permissions + record lock — the core service.
/// Server contract: proposal 20261204220001 (`fn_my_field_rules`,
/// `fn_status_is_locked`, `fn_can_unlock_records`).
void main() {
  const tenant = '00000000-0000-4000-8000-000000000001';
  const userA = '00000000-0000-4000-8000-000000000002';
  const userB = '00000000-0000-4000-8000-000000000003';

  const rulesPayload = {
    'ticket': {'cost': 'hidden', 'customer': 'readonly', 'odd': 'other'},
    'lead': {'score': 'readonly'},
  };

  group('FieldAccessRules', () {
    test('parse: the type\'s codes; unknown levels and shapes are no rule', () {
      final r = FieldAccessRules.parse(rulesPayload, 'ticket');
      expect(r.isHidden('cost'), isTrue);
      expect(r.isReadonly('customer'), isTrue);
      expect(r.isRestricted('odd'), isFalse);
      expect(r.isRestricted('title'), isFalse);
      expect(FieldAccessRules.parse(rulesPayload, 'task').isEmpty, isTrue);
      expect(FieldAccessRules.parse(null, 'ticket').isEmpty, isTrue);
      expect(FieldAccessRules.parse('x', 'ticket').isEmpty, isTrue);
      expect(FieldAccessRules.parse({'ticket': ['cost']}, 'ticket').isEmpty,
          isTrue);
    });

    test('stripNonEditable drops hidden and read-only codes (web parity)', () {
      final r = FieldAccessRules.parse(rulesPayload, 'ticket');
      expect(
        r.stripNonEditable({'cost': 5, 'customer': 'c', 'title': 't'}),
        {'title': 't'},
      );
      expect(r.withoutHidden({'cost': 5, 'customer': 'c'}), {'customer': 'c'});
    });

    test('no rule returns the same map', () {
      final values = {'a': 1};
      expect(identical(FieldAccessRules.none.stripNonEditable(values), values),
          isTrue);
      expect(identical(FieldAccessRules.none.withoutHidden(values), values),
          isTrue);
    });

    test('value equality (didUpdateWidget compares rules)', () {
      expect(FieldAccessRules.parse(rulesPayload, 'lead'),
          FieldAccessRules.parse({'lead': {'score': 'readonly'}}, 'lead'));
      expect(FieldAccessRules.parse(rulesPayload, 'lead') == FieldAccessRules.none,
          isFalse);
    });

    test('RecordLockState.editAllowed', () {
      expect(RecordLockState.open.editAllowed, isTrue);
      expect(const RecordLockState(locked: true).editAllowed, isFalse);
      expect(const RecordLockState(locked: true, canUnlock: true).editAllowed,
          isTrue);
    });
  });

  group('FieldAccessService', () {
    late SupabaseHarness h;
    late MemoryFieldAccessStore store;
    late bool offline;
    late String? user;
    late DateTime clock;

    FieldAccessService service({Duration? timeout}) => FieldAccessService(
          supabase: h.client,
          store: store,
          isOffline: () => offline,
          userId: () => user,
          tenantId: () => tenant,
          now: () => clock,
          timeout: timeout ?? const Duration(seconds: 6),
        );

    final calls = <String, int>{};
    int rpcCalls(String fn) => calls[fn] ?? 0;

    /// Like [SupabaseHarness.stubRpc], counting the calls per function.
    void stub(String fn, {dynamic result, Object? error}) {
      FakeFilterBuilder<dynamic> answer(Invocation _) {
        calls[fn] = rpcCalls(fn) + 1;
        return FakeFilterBuilder<dynamic>(result: result, error: error);
      }

      when(() => h.client.rpc<dynamic>(fn, params: any(named: 'params')))
          .thenAnswer(answer);
      when(() => h.client.rpc<dynamic>(fn)).thenAnswer(answer);
    }

    setUp(() {
      calls.clear();
      h = SupabaseHarness();
      store = MemoryFieldAccessStore();
      offline = false;
      user = userA;
      clock = DateTime(2026, 12, 4, 12);
    });

    group('feature detection', () {
      for (final code in ['PGRST202', '42883']) {
        test('$code → no rule, not locked, no unlock right; nothing thrown',
            () async {
          final missing = PostgrestException(message: 'no function', code: code);
          stub('fn_my_field_rules', error: missing);
          stub('fn_status_is_locked', error: missing);
          stub('fn_can_unlock_records', error: missing);
          final svc = service();

          expect((await svc.rulesFor('ticket')).isEmpty, isTrue);
          expect(
              await svc.isStatusLocked(entityType: 'ticket', status: 'closed'),
              isFalse);
          expect(await svc.canUnlock(), isFalse);
          final lock =
              await svc.lockStateFor(entityType: 'ticket', status: 'closed');
          expect(lock.locked, isFalse);
          expect(lock.editAllowed, isTrue);
        });
      }

      test('a missing function is remembered as "no rule" for offline use',
          () async {
        store.values['field_access_rules_${tenant}_$userA'] = rulesPayload;
        stub('fn_my_field_rules',
            error: const PostgrestException(message: 'x', code: 'PGRST202'));
        await service().rulesFor('ticket');
        offline = true;
        expect((await service().rulesFor('ticket')).isEmpty, isTrue);
      });
    });

    group('rules', () {
      test('calls fn_my_field_rules without params and parses per type',
          () async {
        stub('fn_my_field_rules', result: rulesPayload);
        final svc = service();
        final ticket = await svc.rulesFor('ticket');
        final lead = await svc.rulesFor('lead');
        expect(ticket.isHidden('cost'), isTrue);
        expect(lead.isReadonly('score'), isTrue);
        expect(rpcCalls('fn_my_field_rules'), 1);
        // All types in one call, no parameter (web PtbFieldAccessService).
        expect(
            verify(() => h.client.rpc<dynamic>('fn_my_field_rules',
                params: captureAny(named: 'params'))).captured,
            [null]);
      });

      test('cached for the ttl, then read again', () async {
        stub('fn_my_field_rules', result: rulesPayload);
        final svc = service();
        await svc.rulesFor('ticket');
        clock = clock.add(const Duration(seconds: 59));
        await svc.rulesFor('ticket');
        expect(rpcCalls('fn_my_field_rules'), 1);
        clock = clock.add(const Duration(seconds: 2));
        await svc.rulesFor('ticket');
        expect(rpcCalls('fn_my_field_rules'), 2);
      });

      test('concurrent lookups share one round-trip', () async {
        stub('fn_my_field_rules', result: rulesPayload);
        final svc = service();
        await Future.wait([svc.rulesFor('ticket'), svc.rulesFor('lead')]);
        expect(rpcCalls('fn_my_field_rules'), 1);
      });

      test('another user (other roles) is not served the cached answer',
          () async {
        stub('fn_my_field_rules', result: rulesPayload);
        final svc = service();
        await svc.rulesFor('ticket');
        user = userB;
        await svc.rulesFor('ticket');
        expect(rpcCalls('fn_my_field_rules'), 2);
        expect(store.values.keys, containsAll(<String>[
          'field_access_rules_${tenant}_$userA',
          'field_access_rules_${tenant}_$userB',
        ]));
      });

      test('invalidate forgets the memory copy', () async {
        stub('fn_my_field_rules', result: rulesPayload);
        final svc = service();
        await svc.rulesFor('ticket');
        svc.invalidate();
        await svc.rulesFor('ticket');
        expect(rpcCalls('fn_my_field_rules'), 2);
      });

      test('empty type → no rule, no call', () async {
        stub('fn_my_field_rules', result: rulesPayload);
        expect((await service().rulesFor('  ')).isEmpty, isTrue);
        expect((await service().rulesFor(null)).isEmpty, isTrue);
        expect(rpcCalls('fn_my_field_rules'), 0);
      });
    });

    group('offline', () {
      test('uses the last-known rules without calling the server', () async {
        stub('fn_my_field_rules', result: rulesPayload);
        await service().rulesFor('ticket'); // online: stored
        expect(rpcCalls('fn_my_field_rules'), 1);

        offline = true;
        final r = await service().rulesFor('ticket'); // fresh memory
        expect(r.isHidden('cost'), isTrue);
        expect(rpcCalls('fn_my_field_rules'), 1);
      });

      test('no last-known rules → no restriction', () async {
        offline = true;
        expect((await service().rulesFor('ticket')).isEmpty, isTrue);
        expect(await service().canUnlock(), isFalse);
        expect(
            await service()
                .isStatusLocked(entityType: 'ticket', status: 'closed'),
            isFalse);
        verifyNever(() => h.client.rpc<dynamic>(any()));
        verifyNever(
            () => h.client.rpc<dynamic>(any(), params: any(named: 'params')));
      });

      test('last-known lock and unlock answers are used offline', () async {
        stub('fn_status_is_locked', result: true);
        stub('fn_can_unlock_records', result: true);
        final lock =
            await service().lockStateFor(entityType: 'ticket', status: 'closed');
        expect(lock.locked, isTrue);
        expect(lock.canUnlock, isTrue);

        offline = true;
        final again =
            await service().lockStateFor(entityType: 'ticket', status: 'closed');
        expect(again.locked, isTrue);
        expect(again.canUnlock, isTrue);
      });

      test('a transient server error falls back to the last-known rules',
          () async {
        store.values['field_access_rules_${tenant}_$userA'] = rulesPayload;
        stub('fn_my_field_rules',
            error: const PostgrestException(message: 'boom', code: '500'));
        expect((await service().rulesFor('ticket')).isHidden('cost'), isTrue);
      });

      test('a hanging call times out to the last-known answer (form never '
          'blocked)', () async {
        store.values['field_access_rules_${tenant}_$userA'] = rulesPayload;
        when(() => h.client.rpc<dynamic>('fn_my_field_rules'))
            .thenAnswer((_) => _HangingBuilder());
        final r = await service(timeout: const Duration(milliseconds: 20))
            .rulesFor('ticket');
        expect(r.isHidden('cost'), isTrue);
      });
    });

    group('status lock', () {
      test('asks fn_status_is_locked with tenant, type and status', () async {
        stub('fn_status_is_locked', result: true);
        stub('fn_can_unlock_records', result: false);
        final svc = service();
        final lock = await svc.lockStateFor(entityType: 'ticket', status: 'closed');
        expect(lock.locked, isTrue);
        expect(lock.editAllowed, isFalse);
        final captured = verify(() => h.client.rpc<dynamic>(
                'fn_status_is_locked',
                params: captureAny(named: 'params')))
            .captured;
        expect(captured.single, {
          'p_tenant': tenant,
          'p_entity_type': 'ticket',
          'p_status': 'closed',
        });
      });

      test('unlock right asked only for a locked record', () async {
        stub('fn_status_is_locked', result: false);
        stub('fn_can_unlock_records', result: true);
        final lock =
            await service().lockStateFor(entityType: 'ticket', status: 'open');
        expect(lock.locked, isFalse);
        expect(rpcCalls('fn_can_unlock_records'), 0);
      });

      test('a linked (not standalone) record is never locked; no call',
          () async {
        stub('fn_status_is_locked', result: true);
        final lock = await service().lockStateFor(
            entityType: 'ticket', status: 'closed', isStandalone: false);
        expect(lock.locked, isFalse);
        expect(rpcCalls('fn_status_is_locked'), 0);
      });

      test('no status → not locked, no call', () async {
        stub('fn_status_is_locked', result: true);
        expect(
            await service().isStatusLocked(entityType: 'ticket', status: null),
            isFalse);
        expect(rpcCalls('fn_status_is_locked'), 0);
      });

      test('cached per status', () async {
        stub('fn_status_is_locked', result: true);
        final svc = service();
        await svc.isStatusLocked(entityType: 'ticket', status: 'closed');
        await svc.isStatusLocked(entityType: 'ticket', status: 'closed');
        await svc.isStatusLocked(entityType: 'ticket', status: 'open');
        expect(rpcCalls('fn_status_is_locked'), 2);
      });

      test('a non-true answer is "not locked"', () async {
        stub('fn_status_is_locked', result: null);
        expect(
            await service()
                .isStatusLocked(entityType: 'ticket', status: 'closed'),
            isFalse);
      });
    });
  });
}

/// An RPC that never answers (a dead connection that still looks online).
class _HangingBuilder extends FakeFilterBuilder<dynamic> {
  final Completer<dynamic> _never = Completer<dynamic>();

  @override
  Future<dynamic> timeout(Duration timeLimit,
          {FutureOr<dynamic> Function()? onTimeout}) =>
      _never.future.timeout(timeLimit, onTimeout: onTimeout);
}
