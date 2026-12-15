import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

void main() {
  group('FixflowWorkOrder', () {
    test('parses the sheet row; only open is editable', () {
      final o = FixflowWorkOrder.tryParse({
        'id': 'w1',
        'ticket_id': 't1',
        'currency': 'EUR',
        'status': 'open',
        'price_list_id': null,
      });
      expect(o, isNotNull);
      expect(o!.isOpen, isTrue);
      expect(o.currency, 'EUR');
      for (final s in ['ready_to_invoice', 'invoiced', 'not_billable']) {
        expect(
          FixflowWorkOrder.tryParse({'id': 'w', 'currency': 'TRY', 'status': s})!
              .isOpen,
          isFalse,
          reason: s,
        );
      }
    });

    test('unknown status / missing currency is not a sheet', () {
      expect(
        FixflowWorkOrder.tryParse({'id': 'w', 'currency': 'TRY', 'status': 'x'}),
        isNull,
      );
      expect(
        FixflowWorkOrder.tryParse({'id': 'w', 'status': 'open'}),
        isNull,
      );
      expect(FixflowWorkOrder.tryParse('nope'), isNull);
    });
  });

  group('FixflowWorkOrderLine', () {
    final row = {
      'id': 'l1',
      'work_order_id': 'w1',
      'line_type': 'part',
      'description': 'Filter',
      'quantity': '2.5000',
      'unit_price': 10,
      'tax_rate_percent': '20.00',
      'billable': false,
      'line_total': '30.00',
      'created_by': 'u1',
    };

    test('numeric strings from PostgREST are read; defaults applied', () {
      final l = FixflowWorkOrderLine.tryParse(row)!;
      expect(l.quantity, 2.5);
      expect(l.unitPrice, 10);
      expect(l.taxRatePercent, 20);
      expect(l.lineTotal, 30);
      expect(l.billable, isFalse);
      expect(l.unitCode, 'piece');
      expect(l.createdBy, 'u1');
      expect(l.quantityIsDerived, isFalse);
    });

    test('labour with minutes derives its quantity', () {
      final l = FixflowWorkOrderLine.tryParse({
        ...row,
        'line_type': 'labour',
        'worked_minutes': 90,
      })!;
      expect(l.isLabour, isTrue);
      expect(l.workedMinutes, 90);
      expect(l.quantityIsDerived, isTrue);
    });

    test('bad rows are dropped, not cast', () {
      expect(FixflowWorkOrderLine.tryParse({...row, 'line_type': 'x'}), isNull);
      expect(FixflowWorkOrderLine.tryParse({...row, 'quantity': null}), isNull);
      expect(FixflowWorkOrderLine.tryParse({...row, 'description': ''}), isNull);
    });
  });

  group('totals / cost / catalogue', () {
    test('totals', () {
      final t = FixflowWorkOrderTotals.tryParse({
        'currency': 'TRY',
        'line_count': 3,
        'net_total': '100.00',
        'tax_total': 20,
        'grand_total': '120.00',
        'parts_net': 60,
        'labour_net': 40,
        'labour_minutes': 90,
      })!;
      expect(t.grandTotal, 120);
      expect(t.labourMinutes, 90);
      expect(FixflowWorkOrderTotals.tryParse({'currency': 'TRY'}), isNull);
    });

    test('cost', () {
      final c = FixflowWorkOrderCostTotals.tryParse({
        'currency': 'TRY',
        'cost_total': 50,
        'margin': '70.00',
        'lines_without_cost': 1,
      })!;
      expect(c.margin, 70);
      expect(c.linesWithoutCost, 1);
      expect(FixflowWorkOrderCostTotals.tryParse(null), isNull);
    });

    test('catalogue item line type', () {
      FixflowCatalogItem item(String type) => FixflowCatalogItem.tryParse({
        'id': 'i',
        'name': 'N',
        'code': 'C',
        'item_type': type,
        'list_price': 5,
        'currency': 'TRY',
      })!;
      expect(item('labour').lineType, FixflowLineType.labour);
      expect(item('service').lineType, FixflowLineType.service);
      expect(item('part').lineType, FixflowLineType.part);
      expect(item('product').lineType, FixflowLineType.part);
    });

    test('resolved price: list answer, no_price keeps null price', () {
      final p = FixflowResolvedPrice.tryParse([
        {
          'currency': 'TRY',
          'source': 'price_list',
          'unit_price': '12.5',
          'tax_rate_percent': 20,
          'unit_code': 'piece',
          'unit_unece': 'C62',
        },
      ])!;
      expect(p.unitPrice, 12.5);
      expect(p.taxRatePercent, 20);
      final none = FixflowResolvedPrice.tryParse({
        'currency': 'TRY',
        'source': 'no_price',
        'unit_price': null,
      })!;
      expect(none.unitPrice, isNull);
      expect(FixflowResolvedPrice.tryParse(<Object>[]), isNull);
    });
  });

  group('FixflowWorkOrderRules', () {
    test('hoursOf rounds to 4 decimals like the web', () {
      expect(FixflowWorkOrderRules.hoursOf(60), 1);
      expect(FixflowWorkOrderRules.hoursOf(90), 1.5);
      expect(FixflowWorkOrderRules.hoursOf(20), 0.3333);
    });

    test('labour input: hour / HUR, quantity from minutes', () {
      final i = FixflowWorkOrderLineInput.labour(
        description: 'Repair',
        minutes: 45,
        hourlyRate: 100,
      );
      expect(i.lineType, 'labour');
      expect(i.unitCode, 'hour');
      expect(i.unitUnece, 'HUR');
      expect(i.quantity, 0.75);
      expect(i.workedMinutes, 45);
    });

    test('canAdd: open sheet AND (manage OR assignee)', () {
      bool add(bool open, bool m, bool a) => FixflowWorkOrderRules.canAdd(
        sheetOpen: open,
        canManage: m,
        isAssignee: a,
      );
      expect(add(true, true, false), isTrue);
      expect(add(true, false, true), isTrue);
      expect(add(true, false, false), isFalse);
      expect(add(false, true, true), isFalse); // locked beats everything
    });

    test('canChange: open sheet AND (manage OR own line)', () {
      bool chg(bool open, bool m, String? by, String? uid) =>
          FixflowWorkOrderRules.canChange(
            sheetOpen: open,
            canManage: m,
            lineCreatedBy: by,
            userId: uid,
          );
      expect(chg(true, true, 'x', 'u'), isTrue);
      expect(chg(true, false, 'u', 'u'), isTrue);
      expect(chg(true, false, 'x', 'u'), isFalse);
      expect(chg(true, false, null, null), isFalse);
      expect(chg(false, true, 'u', 'u'), isFalse);
    });

    test('validate mirrors the column checks', () {
      String? v({
        String d = 'ok',
        double q = 1,
        double p = 1,
        double disc = 0,
        double tax = 0,
        int? min,
        bool labour = false,
      }) => FixflowWorkOrderRules.validate(
        description: d,
        quantity: q,
        unitPrice: p,
        discountPct: disc,
        taxRatePercent: tax,
        minutes: min,
        labour: labour,
      );
      expect(v(), isNull);
      expect(v(d: '  '), 'description');
      expect(v(d: 'x' * 501), 'description');
      expect(v(q: 0), 'quantity');
      expect(v(p: -1), 'price');
      expect(v(disc: 101), 'discount');
      expect(v(tax: 100.5), 'tax');
      expect(v(labour: true), 'minutes');
      expect(v(labour: true, min: 0), 'minutes');
      expect(v(labour: true, min: 30, q: 0), isNull); // qty comes from minutes
    });
  });
}
