import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/mem_cache.dart';
import '../../helpers/supabase_fakes.dart';
import 'fixflow_test_utils.dart';

void main() {
  late SupabaseHarness h;
  late FixflowStatusService svc;

  const translations = {
    'status.open': 'Open (tr)',
    'status.assigned': 'Assigned (tr)',
  };

  setUp(() {
    h = SupabaseHarness();
    svc = FixflowStatusService(
      supabase: h.client,
      session: FixflowSession.fixed(
        userId: 'u1',
        tenantId: 't1',
        roles: {'technician'},
      ),
      translate: (k) => translations[k] ?? k,
    );
  });

  group('catalog çevrimdışı', () {
    test('ağ hatasında son başarılı katalog önbellekten (ad çevirisi korunur)',
        () async {
      final cache = MemCache();
      FixflowStatusService mk(SupabaseHarness hh) => FixflowStatusService(
            supabase: hh.client,
            session: FixflowSession.fixed(userId: 'u1', tenantId: 't1'),
            translate: (k) => translations[k] ?? k,
            cache: cache,
          );
      h.stubFrom('status_definitions', result: [
        {
          'code': 'open',
          'name': 'Açık',
          'is_initial': true,
          'sort_order': 0,
          'is_system': true,
          'metadata': null,
        },
      ]);
      expect((await mk(h).catalog('ticket')).nameOf('open'), 'Open (tr)');

      final down = SupabaseHarness();
      down.stubFrom('status_definitions', error: Exception('offline'));
      final c = await mk(down).catalog('ticket');
      expect(c.nameOf('open'), 'Open (tr)');
      expect(c.initialCode, 'open');
    });
  });

  group('catalog', () {
    test('FixFlow platform filtresi + tenant override + i18n + sıralama',
        () async {
      h.stubFrom('status_definitions', result: [
        {
          'code': 'resolved',
          'name': 'Çözüldü',
          'color': '#22C55E',
          'is_final': true,
          'sort_order': 3,
          'is_system': false,
          'metadata': null,
        },
        {
          'code': 'open',
          'name': 'Açık',
          'color': '#3B82F6',
          'is_initial': true,
          'sort_order': 0,
          'is_system': true,
          'metadata': null,
        },
        {
          // Aynı code için tenant satırı sistemi yener.
          'code': 'open',
          'name': 'Açık-T',
          'color': '#000000',
          'is_initial': true,
          'sort_order': 0,
          'is_system': false,
          'metadata': {
            'i18n': {'name': 'status.open'}
          },
        },
        {
          'code': 'assigned',
          'name': 'Atandı',
          'sort_order': 1,
          'is_system': true,
          'metadata': null,
        },
      ]);

      final c = await svc.catalog('ticket');

      expect(c.statuses.map((s) => s.code), ['open', 'assigned', 'resolved']);
      expect(c.byCode('open')!.colorHex, '#000000'); // tenant satırı
      expect(c.nameOf('open'), 'Open (tr)'); // metadata.i18n.name
      expect(c.nameOf('assigned'), 'Assigned (tr)'); // is_system → status.<code>
      expect(c.nameOf('resolved'), 'Çözüldü'); // anahtar yok → DB adı
      expect(c.nameOf('needs_parts'), 'Needs parts'); // tanımsız → humanize
      expect(c.openCodes, ['open', 'assigned']);
      expect(c.finalCodes, ['resolved']);
      expect(c.initialCode, 'open');

      expect(hasEq(h, 'status_definitions', 'entity_type', 'ticket'), isTrue);
      final ors = callsNamed(h, 'status_definitions', 'or');
      expect(ors.single.first,
          contains('platform_id.eq.${FixflowConstants.platformId}'));
    });

    test('memoize: ikinci çağrı ağa gitmez; boş sonuç önbelleğe alınmaz',
        () async {
      h.stubFrom('status_definitions', result: [
        {'code': 'open', 'name': 'Açık', 'sort_order': 0, 'is_system': false},
      ]);
      await svc.catalog('ticket');
      final first = h.queryByTable['status_definitions'];
      await svc.catalog('ticket');
      expect(identical(first, h.queryByTable['status_definitions']), isTrue);

      h.stubFrom('status_definitions', result: <Map<String, dynamic>>[]);
      final empty = await svc.catalog('maintenance');
      expect(empty.statuses, isEmpty);
      final q1 = h.queryByTable['status_definitions'];
      await svc.catalog('maintenance');
      expect(identical(q1, h.queryByTable['status_definitions']), isFalse);
    });

    test('hata → boş katalog (fırlatmaz)', () async {
      h.stubFrom('status_definitions',
          error: const PostgrestException(message: 'boom'));
      final c = await svc.catalog('ticket');
      expect(c.statuses, isEmpty);
    });
  });

  // Which steps there are, for whom and to which status is the server's
  // answer (`fn_status_allowed_next`); until 2026-12-26 the phone worked it out
  // itself from `status_transitions` and a coarse role.
  group('availableTransitions', () {
    late MemCache cache;
    Map<String, dynamic> step(String from, String to,
            {bool comment = false, bool form = false, Object? i18n}) =>
        {
          'from_code': from,
          'to_code': to,
          'transition_id': '$from-$to',
          'name': '$from->$to',
          'requires_comment': comment,
          'requires_confirmation': false,
          'required_form_template_id': form ? 'f1' : null,
          'sort_order': 0,
          if (i18n != null) 'name_i18n': i18n,
        };

    FixflowStatusService as({String user = 'u1'}) => FixflowStatusService(
          supabase: h.client,
          session: FixflowSession.fixed(userId: user, tenantId: 't1'),
          translate: (k) => translations[k] ?? k,
          cache: cache,
        );

    setUp(() {
      cache = MemCache();
      h.stubFrom('status_definitions', result: [
        {'code': 'in_progress', 'name': 'At work', 'sort_order': 2},
        {
          'code': 'cancelled',
          'name': 'Cancelled',
          'is_final': true,
          'sort_order': 9,
        },
      ]);
    });

    test("the server's steps from this status, with the names of the catalogue",
        () async {
      h.stubRpc('fn_status_allowed_next', result: [
        step('assigned', 'in_progress', i18n: {'en': 'Start work'}),
        step('assigned', 'cancelled', comment: true),
        step('assigned', 'on_hold', form: true), // not in the catalogue
        step('open', 'assigned'), // from another status
        step('in_progress', 'cancelled'), // likewise
      ]);
      final list = await as().availableTransitions('ticket', 'assigned');
      expect([for (final t in list) (t.name, t.toStatus.name, t.id)], [
        ('Start work', 'At work', 'assigned-in_progress'),
        ('assigned->cancelled', 'Cancelled', 'assigned-cancelled'),
        ('assigned->on_hold', 'On hold', 'assigned-on_hold'),
      ]);
      expect([for (final t in list) t.requiresComment], [false, true, false]);
      expect([for (final t in list) t.requiresForm], [false, false, true]);
      expect(list[1].toStatus.isFinal, isTrue);
      expect(h.capturedRpcParams('fn_status_allowed_next'),
          {'p_entity_type': 'ticket', 'p_from_code': null, 'p_tenant': 't1'});
      expect(h.queryByTable.containsKey('status_transitions'), isFalse);
    });

    test('without a connection: the last answer, for every status', () async {
      h.stubRpc('fn_status_allowed_next', result: [
        step('assigned', 'in_progress'),
        step('in_progress', 'cancelled'),
      ]);
      await as().availableTransitions('ticket', 'assigned');
      h.stubRpc('fn_status_allowed_next', error: const SocketException('gone'));
      final next = await as().availableTransitions('ticket', 'in_progress');
      expect(next.single.toStatus.code, 'cancelled');
      // Somebody else on this phone has other steps.
      await expectLater(as(user: 'u2').availableTransitions('ticket', 'assigned'),
          throwsA(isA<SocketException>()));
    });

    test('a failure is said; it does not look like "no steps for you"',
        () async {
      h.stubRpc('fn_status_allowed_next',
          result: [step('assigned', 'in_progress')]);
      await as().availableTransitions('ticket', 'assigned');
      h.stubRpc('fn_status_allowed_next',
          error: const PostgrestException(message: 'x', code: '42501'));
      await expectLater(as().availableTransitions('ticket', 'assigned'),
          throwsA(isA<PostgrestException>()));
    });
  });

  group('executeTransition (status-transition EF)', () {
    test('web ile aynı gövde; yorum kırpılır', () async {
      h.stubFunction('status-transition', data: {
        'success': true,
        'data': {'newStatus': 'in_progress'}
      });
      await svc.executeTransition(
        entityType: 'ticket',
        entityId: 'tk1',
        toStatus: 'in_progress',
        comment: '  başladım  ',
      );
      expect(h.capturedFunctionBody('status-transition'), {
        'entityType': 'ticket',
        'entityId': 'tk1',
        'toStatus': 'in_progress',
        'comment': 'başladım',
      });
    });

    test('boş yorum gönderilmez', () async {
      h.stubFunction('status-transition', data: {'success': true});
      await svc.executeTransition(
          entityType: 'ticket', entityId: 'tk1', toStatus: 'resolved',
          comment: '   ');
      expect(h.capturedFunctionBody('status-transition')!.containsKey('comment'),
          isFalse);
    });

    test('2xx-dışı yanıt → FixflowTransitionException(code)', () async {
      h.stubFunction('status-transition',
          error: const FunctionException(status: 400, details: {
            'error': {
              'code': 'ERR_COMMENT_REQUIRED',
              'message': 'This transition requires a comment'
            }
          }));
      await expectLater(
        svc.executeTransition(
            entityType: 'ticket', entityId: 'tk1', toStatus: 'open'),
        throwsA(isA<FixflowTransitionException>()
            .having((e) => e.commentRequired, 'commentRequired', isTrue)),
      );
    });

    test('success:false zarfı → hata', () async {
      h.stubFunction('status-transition', data: {
        'success': false,
        'error': {'code': 'ERR_FORBIDDEN', 'message': 'no'}
      });
      await expectLater(
        svc.executeTransition(
            entityType: 'ticket', entityId: 'tk1', toStatus: 'open'),
        throwsA(isA<FixflowTransitionException>()
            .having((e) => e.forbidden, 'forbidden', isTrue)),
      );
    });

    test('no answer of the server stays a lost connection', () async {
      h.stubFunction('status-transition',
          error: const FunctionException(status: 503));
      await expectLater(
        svc.executeTransition(
            entityType: 'ticket', entityId: 'tk1', toStatus: 'open'),
        throwsA(isA<FunctionException>()),
      );
    });

    test('detaysız FunctionException → EDGE_FUNCTION_ERROR', () async {
      h.stubFunction('status-transition',
          error: const FunctionException(status: 500));
      await expectLater(
        svc.executeTransition(
            entityType: 'ticket', entityId: 'tk1', toStatus: 'open'),
        throwsA(isA<FixflowTransitionException>()
            .having((e) => e.code, 'code', 'EDGE_FUNCTION_ERROR')),
      );
    });
  });
}
