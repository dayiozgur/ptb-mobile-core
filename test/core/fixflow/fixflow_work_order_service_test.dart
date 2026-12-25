import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/supabase_fakes.dart';
import 'fixflow_test_utils.dart';

void main() {
  late SupabaseHarness h;
  late FixflowWorkOrderService svc;

  setUp(() {
    h = SupabaseHarness();
    svc = FixflowWorkOrderService(
      supabase: h.client,
      session: FixflowSession.fixed(userId: 'u1', tenantId: 't1'),
    );
  });

  final sheet = {
    'id': 'w1',
    'ticket_id': 'tk1',
    'currency': 'TRY',
    'status': 'open',
  };
  final lineRow = {
    'id': 'l1',
    'work_order_id': 'w1',
    'line_type': 'part',
    'description': 'Filter',
    'quantity': 2,
    'unit_price': 10,
    'line_total': 20,
    'created_by': 'u1',
  };

  group('load', () {
    test('no sheet -> null (no line query)', () async {
      h.stubFrom('fixflow_work_orders', result: null);
      expect(await svc.load('tk1'), isNull);
      expect(hasEq(h, 'fixflow_work_orders', 'ticket_id', 'tk1'), isTrue);
      expect(h.queryByTable.containsKey('fixflow_work_order_lines'), isFalse);
    });

    test('sheet + lines (ordered) + totals + cost', () async {
      h.stubFrom('fixflow_work_orders', result: sheet);
      h.stubFrom('fixflow_work_order_lines', result: [lineRow]);
      h.stubFrom(
        'fixflow_work_order_totals',
        result: {'currency': 'TRY', 'grand_total': 24, 'line_count': 1},
      );
      h.stubFrom(
        'fixflow_work_order_cost_totals',
        result: {'currency': 'TRY', 'cost_total': 8, 'margin': 12},
      );
      final s = (await svc.load('tk1'))!;
      expect(s.order.id, 'w1');
      expect(s.lines.single.description, 'Filter');
      expect(s.totals!.grandTotal, 24);
      expect(s.cost!.margin, 12);
      expect(hasEq(h, 'fixflow_work_order_lines', 'work_order_id', 'w1'), isTrue);
      expect(callsNamed(h, 'fixflow_work_order_lines', 'order'), isNotEmpty);
    });

    test('no cost row (no permission) -> cost null; a cost failure never blocks',
        () async {
      h.stubFrom('fixflow_work_orders', result: sheet);
      h.stubFrom('fixflow_work_order_lines', result: [lineRow]);
      h.stubFrom('fixflow_work_order_totals', result: null);
      h.stubFrom('fixflow_work_order_cost_totals', result: null);
      var s = (await svc.load('tk1'))!;
      expect(s.cost, isNull);
      expect(s.totals, isNull);
      h.stubFrom(
        'fixflow_work_order_cost_totals',
        error: const PostgrestException(message: 'boom', code: '500'),
      );
      s = (await svc.load('tk1'))!;
      expect(s.cost, isNull);
      expect(s.lines, hasLength(1));
    });

    test('unreadable sheet row throws; missing table is "pending"', () async {
      h.stubFrom('fixflow_work_orders', result: {'id': 'w1'});
      await expectLater(svc.load('tk1'), throwsStateError);
      h.stubFrom(
        'fixflow_work_orders',
        error: const PostgrestException(message: 'no table', code: 'PGRST205'),
      );
      Object? caught;
      try {
        await svc.load('tk1');
      } catch (e) {
        caught = e;
      }
      expect(FixflowWorkOrderService.isPendingError(caught), isTrue);
    });

    test('isPendingError: only the four "missing" codes', () {
      for (final c in ['42P01', 'PGRST205', 'PGRST202', '42883']) {
        expect(
          FixflowWorkOrderService.isPendingError(
            PostgrestException(message: 'x', code: c),
          ),
          isTrue,
          reason: c,
        );
      }
      expect(
        FixflowWorkOrderService.isPendingError(
          const PostgrestException(message: 'x', code: '42501'),
        ),
        isFalse,
      );
      expect(FixflowWorkOrderService.isPendingError(StateError('x')), isFalse);
      expect(FixflowWorkOrderService.isPendingError(null), isFalse);
    });
  });

  group('permission + sheet', () {
    test('canManage reads fn_has_permission; any failure -> false', () async {
      h.stubRpc('fn_has_permission', result: true);
      expect(await svc.canManage(), isTrue);
      h.stubRpc('fn_has_permission', result: false);
      expect(await svc.canManage(), isFalse);
      h.stubRpc(
        'fn_has_permission',
        error: const PostgrestException(message: 'x', code: '42883'),
      );
      expect(await svc.canManage(), isFalse);
    });

    test('openSheet: tenant currency, ticket id, no tenant_id from the client',
        () async {
      h.stubFrom('tenants', result: {'default_currency': 'EUR'});
      h.stubFrom('fixflow_work_orders', result: {...sheet, 'currency': 'EUR'});
      final o = await svc.openSheet('tk1');
      expect(o.currency, 'EUR');
      final payload = insertedPayload(h, 'fixflow_work_orders');
      expect(payload, {'ticket_id': 'tk1', 'currency': 'EUR'});
    });

    test('tenantCurrency falls back to TRY', () async {
      h.stubFrom('tenants', result: null);
      expect(await svc.tenantCurrency(), 'TRY');
      h.stubFrom('tenants', error: StateError('x'));
      expect(await svc.tenantCurrency(), 'TRY');
    });
  });

  group('catalogue', () {
    test('search: active only, sanitised or-filter, 25 rows, by name', () async {
      h.stubFrom('catalog_items', result: [
        {
          'id': 'i1',
          'name': 'Filter',
          'code': 'F-1',
          'item_type': 'part',
          'list_price': 5,
          'currency': 'TRY',
        },
        {'id': 'bad'}, // unreadable row is dropped
      ]);
      final r = await svc.searchItems('fil,ter(%)');
      expect(r.single.name, 'Filter');
      expect(hasEq(h, 'catalog_items', 'active', true), isTrue);
      final or = callsNamed(h, 'catalog_items', 'or').single.first as String;
      expect(or, 'name.ilike.%fil ter%,code.ilike.%fil ter%');
      expect(callsNamed(h, 'catalog_items', 'limit').single.first, 25);
    });

    test('empty text: no or-filter', () async {
      h.stubFrom('catalog_items', result: <Map<String, dynamic>>[]);
      await svc.searchItems('  ');
      expect(callsNamed(h, 'catalog_items', 'or'), isEmpty);
    });

    test('resolvePrice parses the answer; a failure gives null', () async {
      h.stubRpc('fn_catalog_resolve_price', result: [
        {
          'currency': 'TRY',
          'source': 'price_list',
          'unit_price': 12,
          'tax_rate_percent': 20,
          'unit_code': 'piece',
          'unit_unece': 'C62',
        },
      ]);
      final p = await svc.resolvePrice('i1', currency: 'TRY');
      expect(p!.unitPrice, 12);
      h.stubRpc('fn_catalog_resolve_price', error: StateError('x'));
      expect(await svc.resolvePrice('i1', currency: 'TRY'), isNull);
    });
  });

  group('line writes', () {
    test('addLine (part): payload without tenant/author/totals, no minutes',
        () async {
      h.stubFrom('fixflow_work_order_lines', result: lineRow);
      await svc.addLine(
        'w1',
        const FixflowWorkOrderLineInput(
          lineType: 'part',
          itemId: 'i1',
          description: '  Filter ',
          quantity: 2,
          unitPrice: 10,
          taxRatePercent: 20,
          sortOrder: 3,
        ),
      );
      final p = insertedPayload(h, 'fixflow_work_order_lines');
      expect(p['work_order_id'], 'w1');
      expect(p['description'], 'Filter');
      expect(p['item_id'], 'i1');
      expect(p['worked_minutes'], isNull);
      expect(p['sort_order'], 3);
      expect(p['billable'], true);
      for (final k in ['tenant_id', 'created_by', 'line_total', 'line_net']) {
        expect(p.containsKey(k), isFalse, reason: k);
      }
    });

    test('addLine (labour): hour/HUR + worked minutes', () async {
      h.stubFrom('fixflow_work_order_lines',
          result: {...lineRow, 'line_type': 'labour', 'worked_minutes': 90});
      await svc.addLine(
        'w1',
        FixflowWorkOrderLineInput.labour(
          description: 'Repair',
          minutes: 90,
          hourlyRate: 100,
        ),
      );
      final p = insertedPayload(h, 'fixflow_work_order_lines');
      expect(p['line_type'], 'labour');
      expect(p['unit_code'], 'hour');
      expect(p['unit_unece'], 'HUR');
      expect(p['quantity'], 1.5);
      expect(p['worked_minutes'], 90);
    });

    test('updateQuantity: quantity, or minutes on a derived labour line',
        () async {
      h.stubFrom('fixflow_work_order_lines', result: [lineRow]);
      final part = FixflowWorkOrderLine.tryParse(lineRow)!;
      await svc.updateQuantity(part, 4);
      expect(callsNamed(h, 'fixflow_work_order_lines', 'update').single.first,
          {'quantity': 4.0});
      expect(hasEq(h, 'fixflow_work_order_lines', 'id', 'l1'), isTrue);
      expect(
          hasEq(h, 'fixflow_work_order_lines', 'quantity', part.quantity), isTrue);

      final labourRow = {...lineRow, 'line_type': 'labour', 'worked_minutes': 60};
      h.stubFrom('fixflow_work_order_lines', result: [labourRow]);
      await svc.updateQuantity(FixflowWorkOrderLine.tryParse(labourRow)!, 75);
      expect(callsNamed(h, 'fixflow_work_order_lines', 'update').single.first,
          {'worked_minutes': 75});
      // Only while the line still says what the person saw.
      expect(hasEq(h, 'fixflow_work_order_lines', 'worked_minutes', 60), isTrue);
    });

    test('a refused update / delete (no row) rejects', () async {
      h.stubFrom('fixflow_work_order_lines', result: <Map<String, dynamic>>[]);
      await expectLater(
        svc.updateQuantity(FixflowWorkOrderLine.tryParse(lineRow)!, 3),
        throwsStateError,
      );
      await expectLater(svc.removeLine('l1'), throwsStateError);
    });

    test('removeLine deletes by id', () async {
      h.stubFrom('fixflow_work_order_lines', result: [
        {'id': 'l1'},
      ]);
      await svc.removeLine('l1');
      expect(callsNamed(h, 'fixflow_work_order_lines', 'delete'), isNotEmpty);
      expect(hasEq(h, 'fixflow_work_order_lines', 'id', 'l1'), isTrue);
    });
  });
}
