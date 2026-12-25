import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MockWo extends Mock implements FixflowWorkOrderService {}

class _MockWrites extends Mock implements FixflowJobWrites {}

class _FakeLine extends Fake implements FixflowWorkOrderLine {}

class _FakeInput extends Fake implements FixflowWorkOrderLineInput {}

/// Widget tests of the "Parts & labour" section of the ticket detail. The
/// service is swapped through [FixflowServices.override]; the locator is empty
/// so `ffT` falls back to the English literals.
void main() {
  late _MockWo wo;

  FixflowWorkOrder order({String status = 'open'}) => FixflowWorkOrder(
    id: 'w1',
    ticketId: 'tk1',
    currency: 'TRY',
    status: status,
  );

  FixflowWorkOrderLine line(
    String id,
    String name, {
    String type = 'part',
    String createdBy = 'other',
    double qty = 2,
    double price = 10,
    double total = 24,
    int? minutes,
  }) => FixflowWorkOrderLine(
    id: id,
    workOrderId: 'w1',
    lineType: type,
    description: name,
    quantity: qty,
    unitPrice: price,
    taxRatePercent: 20,
    lineTotal: total,
    createdBy: createdBy,
    workedMinutes: minutes,
  );

  const totals = FixflowWorkOrderTotals(
    currency: 'TRY',
    lineCount: 2,
    netTotal: 100,
    taxTotal: 20,
    grandTotal: 120,
    partsNet: 60,
    labourNet: 40,
    labourMinutes: 90,
  );

  FixflowWorkOrderSnapshot snap({
    String status = 'open',
    List<FixflowWorkOrderLine>? lines,
    FixflowWorkOrderCostTotals? cost,
  }) => FixflowWorkOrderSnapshot(
    order: order(status: status),
    lines:
        lines ??
        [
          line('l1', 'Filter', createdBy: 'me'),
          line(
            'l2',
            'Repair',
            type: 'labour',
            qty: 1.5,
            price: 100,
            total: 150,
            minutes: 90,
          ),
        ],
    totals: totals,
    cost: cost,
  );

  void stubLoad(
    FixflowWorkOrderSnapshot? s, {
    bool manage = true,
    String? uid = 'me',
  }) {
    when(() => wo.load(any())).thenAnswer((_) async => s);
    when(() => wo.canManage()).thenAnswer((_) async => manage);
    when(() => wo.userId).thenReturn(uid);
    if (s != null) when(() => wo.snapshot(any())).thenAnswer((_) async => s);
  }

  Future<void> pump(
    WidgetTester tester, {
    String? assignedTo,
    bool offline = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
      theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: FixflowWorkOrderLinesSection(
              ticketId: 'tk1',
              assignedTo: assignedTo,
              isOffline: () => offline,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUpAll(() {
    registerFallbackValue(_FakeLine());
    registerFallbackValue(_FakeInput());
    registerFallbackValue(order());
  });

  setUp(() async {
    await sl.reset();
    wo = _MockWo();
    FixflowServices.override(workOrders: wo);
  });

  tearDown(() async {
    FixflowServices.reset();
    await sl.reset();
  });

  testWidgets('manager: lines, totals, add / edit / delete are offered', (
    tester,
  ) async {
    stubLoad(snap());
    await pump(tester);
    expect(find.text('Parts & labour'), findsOneWidget);
    expect(find.text('Filter'), findsOneWidget);
    expect(find.text('Repair'), findsOneWidget);
    expect(find.byKey(const Key('fixflow_wo_add_line')), findsOneWidget);
    expect(find.byKey(const Key('fixflow_wo_edit_l1')), findsOneWidget);
    expect(find.byKey(const Key('fixflow_wo_delete_l2')), findsOneWidget);
    expect(find.textContaining('120.00 TRY'), findsWidgets);
    expect(find.byKey(const Key('fixflow_wo_grand_total')), findsOneWidget);
    expect(find.text('1 h 30 min'), findsWidgets); // labour minutes
    expect(find.byKey(const Key('fixflow_wo_cost')), findsNothing);
  });

  testWidgets('cost totals show only when the cost view returned a row', (
    tester,
  ) async {
    stubLoad(
      snap(
        cost: const FixflowWorkOrderCostTotals(
          currency: 'TRY',
          costTotal: 50,
          margin: 70,
          linesWithoutCost: 1,
        ),
      ),
    );
    await pump(tester);
    expect(find.byKey(const Key('fixflow_wo_cost')), findsOneWidget);
    expect(find.text('Lines without cost'), findsOneWidget);
  });

  testWidgets('locked sheet: read-only with the lock message', (tester) async {
    stubLoad(snap(status: 'ready_to_invoice'));
    await pump(tester, assignedTo: 'me');
    expect(find.byKey(const Key('fixflow_wo_locked')), findsOneWidget);
    expect(find.textContaining('Ready to invoice'), findsOneWidget);
    expect(find.byKey(const Key('fixflow_wo_add_line')), findsNothing);
    expect(find.byKey(const Key('fixflow_wo_edit_l1')), findsNothing);
    expect(find.byKey(const Key('fixflow_wo_delete_l1')), findsNothing);
    expect(find.text('Filter'), findsOneWidget); // still visible
  });

  testWidgets('no permission: view-only; own line is still changeable', (
    tester,
  ) async {
    stubLoad(snap(), manage: false);
    await pump(tester); // not the assignee
    expect(find.byKey(const Key('fixflow_wo_add_line')), findsNothing);
    expect(find.byKey(const Key('fixflow_wo_view_only')), findsOneWidget);
    expect(find.byKey(const Key('fixflow_wo_edit_l1')), findsOneWidget); // own
    expect(find.byKey(const Key('fixflow_wo_edit_l2')), findsNothing); // other
    expect(find.byKey(const Key('fixflow_wo_delete_l2')), findsNothing);
  });

  testWidgets('the assignee may add lines without the manage permission', (
    tester,
  ) async {
    stubLoad(snap(), manage: false);
    await pump(tester, assignedTo: 'me');
    expect(find.byKey(const Key('fixflow_wo_add_line')), findsOneWidget);
  });

  testWidgets('add a free-text line: validated, then sent', (tester) async {
    stubLoad(snap());
    when(() => wo.addLine(any(), any())).thenAnswer(
      (_) async => line('l3', 'Cable'),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('fixflow_wo_add_line')));
    await tester.pumpAndSettle();

    // empty description is refused
    await tester.tap(find.byKey(const Key('fixflow_wo_save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fixflow_wo_error')), findsOneWidget);
    verifyNever(() => wo.addLine(any(), any()));

    await tester.enterText(find.byKey(const Key('fixflow_wo_desc')), 'Cable');
    await tester.enterText(find.byKey(const Key('fixflow_wo_qty')), '3');
    await tester.enterText(find.byKey(const Key('fixflow_wo_price')), '12,5');
    await tester.enterText(find.byKey(const Key('fixflow_wo_tax')), '20');
    await tester.tap(find.byKey(const Key('fixflow_wo_save')));
    await tester.pumpAndSettle();

    final input =
        verify(() => wo.addLine('w1', captureAny())).captured.single
            as FixflowWorkOrderLineInput;
    expect(input.lineType, 'part');
    expect(input.itemId, isNull);
    expect(input.description, 'Cable');
    expect(input.quantity, 3);
    expect(input.unitPrice, 12.5);
    expect(input.taxRatePercent, 20);
    expect(find.text('Line added.'), findsOneWidget);
  });

  testWidgets('catalogue search fills the price-list price and tax', (
    tester,
  ) async {
    stubLoad(snap());
    when(() => wo.searchItems(any())).thenAnswer(
      (_) async => const [
        FixflowCatalogItem(
          id: 'i1',
          code: 'F-1',
          name: 'Oil filter',
          itemType: 'part',
          listPrice: 99,
          currency: 'TRY',
        ),
      ],
    );
    when(
      () => wo.resolvePrice(
        any(),
        currency: any(named: 'currency'),
        quantity: any(named: 'quantity'),
      ),
    ).thenAnswer(
      (_) async => const FixflowResolvedPrice(
        currency: 'TRY',
        source: 'price_list',
        unitPrice: 42,
        taxRatePercent: 20,
        unitCode: 'piece',
        unitUnece: 'C62',
      ),
    );
    when(() => wo.addLine(any(), any())).thenAnswer(
      (_) async => line('l3', 'Oil filter'),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('fixflow_wo_add_line')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('fixflow_wo_search')), 'oil');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fixflow_wo_result_i1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fixflow_wo_item_chip')), findsOneWidget);
    expect(find.byKey(const Key('fixflow_wo_no_price')), findsNothing);
    await tester.tap(find.byKey(const Key('fixflow_wo_save')));
    await tester.pumpAndSettle();

    final input =
        verify(() => wo.addLine('w1', captureAny())).captured.single
            as FixflowWorkOrderLineInput;
    expect(input.itemId, 'i1');
    expect(input.description, 'Oil filter');
    expect(input.unitPrice, 42); // price list, not the list price 99
    expect(input.taxRatePercent, 20);
    expect(input.unitCode, 'piece');
    expect(input.unitUnece, 'C62');
  });

  testWidgets('no price-list entry: the person is asked to type the price', (
    tester,
  ) async {
    stubLoad(snap());
    when(() => wo.searchItems(any())).thenAnswer(
      (_) async => const [
        FixflowCatalogItem(
          id: 'i2',
          code: '',
          name: 'Gasket',
          itemType: 'part',
          listPrice: 7,
          currency: 'TRY',
        ),
      ],
    );
    when(
      () => wo.resolvePrice(
        any(),
        currency: any(named: 'currency'),
        quantity: any(named: 'quantity'),
      ),
    ).thenAnswer(
      (_) async =>
          const FixflowResolvedPrice(currency: 'TRY', source: 'no_price'),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('fixflow_wo_add_line')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('fixflow_wo_search')), 'gas');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fixflow_wo_result_i2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fixflow_wo_no_price')), findsOneWidget);
  });

  testWidgets('labour line: minutes in, hours out', (tester) async {
    stubLoad(snap());
    when(() => wo.addLine(any(), any())).thenAnswer(
      (_) async => line('l3', 'Fix', type: 'labour'),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('fixflow_wo_add_line')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fixflow_wo_type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Labour').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('fixflow_wo_desc')), 'Fix');
    await tester.enterText(find.byKey(const Key('fixflow_wo_qty')), '90');
    await tester.enterText(find.byKey(const Key('fixflow_wo_price')), '100');
    await tester.tap(find.byKey(const Key('fixflow_wo_save')));
    await tester.pumpAndSettle();
    final input =
        verify(() => wo.addLine('w1', captureAny())).captured.single
            as FixflowWorkOrderLineInput;
    expect(input.lineType, 'labour');
    expect(input.workedMinutes, 90);
    expect(input.quantity, 1.5);
    expect(input.unitUnece, 'HUR');
  });

  testWidgets('edit quantity: positive number only, then updated', (
    tester,
  ) async {
    stubLoad(snap());
    when(() => wo.updateQuantity(any(), any())).thenAnswer(
      (_) async => line('l1', 'Filter'),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('fixflow_wo_edit_l1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('fixflow_wo_qty_field')), '0');
    await tester.tap(find.byKey(const Key('fixflow_wo_qty_save')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a quantity above zero.'), findsOneWidget);
    verifyNever(() => wo.updateQuantity(any(), any()));

    await tester.enterText(find.byKey(const Key('fixflow_wo_qty_field')), '5');
    await tester.tap(find.byKey(const Key('fixflow_wo_qty_save')));
    await tester.pumpAndSettle();
    verify(() => wo.updateQuantity(any(that: isA<FixflowWorkOrderLine>()), 5))
        .called(1);
    expect(find.text('Line updated.'), findsOneWidget);
  });

  testWidgets('edit a labour line changes its minutes', (tester) async {
    stubLoad(snap());
    when(() => wo.updateQuantity(any(), any())).thenAnswer(
      (_) async => line('l2', 'Repair', type: 'labour'),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('fixflow_wo_edit_l2')));
    await tester.pumpAndSettle();
    expect(find.text('Minutes'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('fixflow_wo_qty_field')), '120');
    await tester.tap(find.byKey(const Key('fixflow_wo_qty_save')));
    await tester.pumpAndSettle();
    verify(() => wo.updateQuantity(any(), 120)).called(1);
  });

  testWidgets('delete asks first, then removes', (tester) async {
    stubLoad(snap());
    when(() => wo.removeLine(any())).thenAnswer((_) async {});
    await pump(tester);
    await tester.tap(find.byKey(const Key('fixflow_wo_delete_l1')));
    await tester.pumpAndSettle();
    verifyNever(() => wo.removeLine(any()));
    await tester.tap(find.byKey(const Key('fixflow_wo_delete_confirm')));
    await tester.pumpAndSettle();
    verify(() => wo.removeLine('l1')).called(1);
    expect(find.text('Line deleted.'), findsOneWidget);
  });

  testWidgets('a refused write (locked meanwhile) is shown, not swallowed', (
    tester,
  ) async {
    stubLoad(snap());
    when(() => wo.removeLine(any())).thenThrow(StateError('not permitted'));
    await pump(tester);
    await tester.tap(find.byKey(const Key('fixflow_wo_delete_l1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fixflow_wo_delete_confirm')));
    await tester.pumpAndSettle();
    expect(
      find.text('The sheet is locked or you are not allowed to change this line.'),
      findsOneWidget,
    );
  });

  testWidgets('offline: every write is refused with the offline message', (
    tester,
  ) async {
    stubLoad(snap());
    await pump(tester, offline: true);
    await tester.tap(find.byKey(const Key('fixflow_wo_add_line')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fixflow_wo_save')), findsNothing); // no dialog
    expect(find.textContaining('You are offline'), findsOneWidget);
    verifyNever(() => wo.addLine(any(), any()));

    await tester.tap(find.byKey(const Key('fixflow_wo_delete_l1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fixflow_wo_delete_confirm')), findsNothing);
    verifyNever(() => wo.removeLine(any()));
  });

  testWidgets('no sheet yet: start button for those who may; sheet opens', (
    tester,
  ) async {
    stubLoad(null);
    when(() => wo.openSheet(any())).thenAnswer((_) async => order());
    await pump(tester);
    expect(find.text('No parts or labour recorded yet.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('fixflow_wo_start')));
    await tester.pumpAndSettle();
    verify(() => wo.openSheet('tk1')).called(1);
    expect(find.byKey(const Key('fixflow_wo_add_line')), findsOneWidget);
    expect(find.text('No lines yet.'), findsOneWidget);
  });

  testWidgets('no sheet and no permission: nothing to start', (tester) async {
    stubLoad(null, manage: false);
    await pump(tester);
    expect(find.byKey(const Key('fixflow_wo_start')), findsNothing);
  });

  testWidgets('tables not applied yet: the section is hidden', (tester) async {
    when(() => wo.load(any())).thenThrow(
      const PostgrestException(message: 'no table', code: 'PGRST205'),
    );
    when(() => wo.canManage()).thenAnswer((_) async => true);
    when(() => wo.userId).thenReturn('me');
    await pump(tester);
    expect(find.text('Parts & labour'), findsNothing);
  });

  testWidgets('a real load error shows retry, then recovers', (tester) async {
    var fail = true;
    when(() => wo.load(any())).thenAnswer((_) async {
      if (fail) throw const PostgrestException(message: 'x', code: '500');
      return snap();
    });
    when(() => wo.canManage()).thenAnswer((_) async => true);
    when(() => wo.userId).thenReturn('me');
    when(() => wo.snapshot(any())).thenAnswer((_) async => snap());
    await pump(tester);
    expect(find.text('The lines could not be loaded.'), findsOneWidget);
    fail = false;
    await tester.tap(find.byKey(const Key('fixflow_wo_retry')));
    await tester.pumpAndSettle();
    expect(find.text('Filter'), findsOneWidget);
  });

  group('a technician', () {
    /// Opens the form of a new line.
    Future<void> open(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('fixflow_wo_add_line')));
      await tester.pumpAndSettle();
    }

    testWidgets('sees what was used, not what it costs', (tester) async {
      stubLoad(snap(), manage: false);
      await pump(tester, assignedTo: 'me');
      expect(find.text('Filter'), findsOneWidget);
      expect(find.textContaining('TRY'), findsNothing);
      expect(find.textContaining('20%'), findsNothing);
      expect(find.text('Labour time'), findsOneWidget);
      await open(tester);
      expect(find.byKey(const Key('fixflow_wo_price')), findsNothing);
      expect(find.byKey(const Key('fixflow_wo_tax')), findsNothing);
      expect(
          find.byKey(const Key('fixflow_wo_price_by_office')), findsOneWidget);
    });

    testWidgets('picks a catalogue item: its price goes along unseen',
        (tester) async {
      stubLoad(snap(), manage: false);
      when(() => wo.searchItems(any())).thenAnswer((_) async => const [
            FixflowCatalogItem(
                id: 'i1',
                code: 'F-1',
                name: 'Oil filter',
                itemType: 'part',
                listPrice: 99,
                currency: 'TRY'),
          ]);
      when(() => wo.resolvePrice(any(),
              currency: any(named: 'currency'),
              quantity: any(named: 'quantity')))
          .thenAnswer((_) async => const FixflowResolvedPrice(
              currency: 'TRY',
              source: 'price_list',
              unitPrice: 42,
              taxRatePercent: 20,
              unitCode: 'piece',
              unitUnece: 'C62'));
      when(() => wo.addLine(any(), any()))
          .thenAnswer((_) async => line('l3', 'Oil filter'));
      await pump(tester, assignedTo: 'me');
      await open(tester);
      await tester.enterText(find.byKey(const Key('fixflow_wo_search')), 'oil');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('fixflow_wo_result_i1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('42'), findsNothing);
      await tester.tap(find.byKey(const Key('fixflow_wo_save')));
      await tester.pumpAndSettle();
      final input = verify(() => wo.addLine('w1', captureAny())).captured.single
          as FixflowWorkOrderLineInput;
      expect(input.unitPrice, 42);
      expect(input.taxRatePercent, 20);
    });

    testWidgets('labour: the day of the work, today unless another is chosen',
        (tester) async {
      stubLoad(snap(), manage: false);
      when(() => wo.addLine(any(), any()))
          .thenAnswer((_) async => line('l3', 'Fix', type: 'labour'));
      await pump(tester, assignedTo: 'me');
      Future<String?> add({bool yesterday = false}) async {
        await open(tester);
        await tester.tap(find.byKey(const Key('fixflow_wo_type')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Labour').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('fixflow_wo_desc')), 'Fix');
        await tester.enterText(find.byKey(const Key('fixflow_wo_qty')), '30');
        if (yesterday) {
          final field = tester
              .widget<FixflowDayField>(find.byKey(const Key('fixflow_wo_day')));
          field.onChanged(DateTime(2026, 12, 3));
          await tester.pump();
          expect(find.text('03.12.2026'), findsOneWidget);
        }
        await tester.tap(find.byKey(const Key('fixflow_wo_save')));
        await tester.pumpAndSettle();
        return (verify(() => wo.addLine('w1', captureAny())).captured.single
                as FixflowWorkOrderLineInput)
            .performedOn;
      }

      expect(await add(), AppClock.todayYmd());
      expect(await add(yesterday: true), '2026-12-03');
    });

    testWidgets('an amount somebody else changed meanwhile is told, with it',
        (tester) async {
      stubLoad(snap());
      when(() => wo.updateQuantity(any(), any()))
          .thenThrow(StateError('changed'));
      await pump(tester);
      when(() => wo.snapshot(any())).thenAnswer((_) async =>
          snap(lines: [line('l1', 'Filter', createdBy: 'me', qty: 7)]));
      await tester.tap(find.byKey(const Key('fixflow_wo_edit_l1')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('fixflow_wo_qty_field')), '3');
      await tester.tap(find.byKey(const Key('fixflow_wo_qty_save')));
      await tester.pumpAndSettle();
      expect(find.textContaining('changed this amount meanwhile: 7'),
          findsOneWidget);
    });

    testWidgets('what the server refuses is still there to copy',
        (tester) async {
      stubLoad(snap(), manage: false);
      when(() => wo.addLine(any(), any())).thenThrow(const PostgrestException(
          message: 'new row violates row-level security', code: '42501'));
      await pump(tester, assignedTo: 'me');
      await open(tester);
      await tester.enterText(
          find.byKey(const Key('fixflow_wo_desc')), '[AI-TEST] belt B-17');
      await tester.tap(find.byKey(const Key('fixflow_wo_save')));
      await tester.pumpAndSettle();
      expect(find.textContaining('The sheet is locked'), findsOneWidget);
      expect(find.textContaining('[AI-TEST] belt B-17'), findsOneWidget);
      expect(find.byKey(const Key('refused_now_copy')), findsOneWidget);
    });
  });

  group('without a connection', () {
    late _MockWrites writes;
    late List<PendingOperation> waiting;
    var held = 0;

    setUp(() {
      held = 0;
      waiting = [];
      writes = _MockWrites();
      when(() => writes.canHold).thenReturn(true);
      when(() => writes.addLine(
            entityType: any(named: 'entityType'),
            id: any(named: 'id'),
            line: any(named: 'line'),
            workOrderId: any(named: 'workOrderId'),
            code: any(named: 'code'),
          )).thenAnswer((_) async => true);
      FixflowServices.override(writes: writes);
    });

    Future<void> show(WidgetTester tester,
        {bool saved = true, bool mine = true}) async {
      await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: FixflowWorkOrderLinesSection(
              ticketId: 'm1',
              entityType: 'maintenance',
              isMine: mine,
              code: 'MNT-1',
              saved: saved,
              waiting: waiting,
              onHeld: () => held++,
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('a part can be entered and waits; nothing says "none"',
        (tester) async {
      await show(tester);
      expect(find.textContaining('No parts or labour'), findsNothing);
      expect(find.text('This is shown when there is a connection.'),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('fixflow_wo_add_line')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fixflow_wo_search')), findsNothing);
      expect(find.textContaining('The catalogue needs a connection'),
          findsOneWidget);
      await tester.enterText(
          find.byKey(const Key('fixflow_wo_desc')), '[AI-TEST] fuse');
      await tester.tap(find.byKey(const Key('fixflow_wo_save')));
      await tester.pumpAndSettle();
      final line = verify(() => writes.addLine(
            entityType: 'maintenance',
            id: 'm1',
            line: captureAny(named: 'line'),
            workOrderId: null,
            code: 'MNT-1',
          )).captured.single as FixflowWorkOrderLineInput;
      expect(line.description, '[AI-TEST] fuse');
      expect(held, 1);
      expect(find.textContaining('Kept on this phone. It is sent'),
          findsOneWidget);
      verifyNever(() => wo.load(any(), entityType: any(named: 'entityType')));
    });

    testWidgets('somebody who does not do the job is offered nothing',
        (tester) async {
      await show(tester, mine: false);
      expect(find.byKey(const Key('fixflow_wo_add_line')), findsNothing);
    });

    testWidgets('a waiting line is shown, and the sheet is read when it is sent',
        (tester) async {
      when(() => wo.load(any(), entityType: any(named: 'entityType')))
          .thenAnswer((_) async => snap());
      when(() => wo.canManage()).thenAnswer((_) async => false);
      when(() => wo.userId).thenReturn('me');
      waiting = [
        PendingOperation(
          id: 'op1',
          type: PendingOperationType.create,
          entityType: kFixflowLineOpType,
          entityId: 'm1',
          data: const {},
          typed: '[AI-TEST] fuse',
          createdAt: DateTime.utc(2026, 12, 3, 9),
        ),
      ];
      await show(tester);
      expect(find.text('[AI-TEST] fuse'), findsOneWidget);
      await show(tester, saved: false);
      verify(() => wo.load('m1', entityType: 'maintenance')).called(1);
      expect(find.text('Filter'), findsOneWidget);
      waiting = [];
      await show(tester, saved: false);
      verify(() => wo.load('m1', entityType: 'maintenance')).called(1);
      expect(find.text('[AI-TEST] fuse'), findsNothing);
    });
  });
}
