import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

const _svg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2 2"><rect width="2" height="2"/></svg>';

const _statuses = [
  DynStatus(code: 'done', name: 'Done', color: '#22c55e', sortOrder: 3),
  DynStatus(code: 'open', name: 'Open', color: '#3b82f6', sortOrder: 1),
  DynStatus(code: 'doing', name: 'In progress', sortOrder: 2),
  DynStatus(code: 'lost', name: 'Lost', sortOrder: 4, isCancel: true),
];

void main() {
  setUp(() {
    DynI18n.override = null;
    DynStatusSource.override = null;
    DynBarcodeClient.override = null;
  });

  group('DynKanbanWidget', () {
    final rows = [
      {'id': '1', 'st': 'open', 'name': 'A', 'info': 'x'},
      {'id': '2', 'st': 'done', 'name': 'B'},
      {'id': '3', 'st': 'open', 'name': 'C'},
      {'id': '4', 'st': 'weird', 'name': 'D'},
    ];

    testWidgets('not configured without a column', (t) async {
      await t.pumpWidget(_host(const DynKanbanWidget([], {})));
      expect(find.textContaining('Choose the status column'), findsOneWidget);
    });

    testWidgets('distinct values as columns, cards, read-only note', (t) async {
      await t.pumpWidget(_host(DynKanbanWidget(rows, const {
        'columnField': 'st',
        'cardTitleField': 'name',
        'cardDetailField': 'info'
      })));
      expect(find.text('open'), findsOneWidget);
      expect(find.text('weird'), findsOneWidget);
      expect(find.text('A'), findsOneWidget);
      expect(find.text('x'), findsOneWidget);
      expect(find.textContaining('read-only'), findsOneWidget);
    });

    testWidgets('status definitions: order, names, unmatched counted',
        (t) async {
      DynStatusSource.override = (_) async => _statuses;
      await t.pumpWidget(_host(DynKanbanWidget(rows, const {
        'columnField': 'st',
        'cardTitleField': 'name',
        'entityType': 'work'
      })));
      await t.pumpAndSettle();
      final open = t.getTopLeft(find.text('Open')).dy;
      final doing = t.getTopLeft(find.text('In progress')).dy;
      final done = t.getTopLeft(find.text('Done')).dy;
      expect(open < doing && doing < done, isTrue);
      expect(
          find.textContaining('1 record(s) match no column'), findsOneWidget);
      expect(find.text('D'), findsNothing);
      expect(find.text('No records'), findsWidgets); // doing + lost empty
    });

    testWidgets('page size caps cards, tap opens the record', (t) async {
      Map<String, dynamic>? opened;
      await t.pumpWidget(_host(DynKanbanWidget(
        [
          for (var i = 0; i < 7; i++)
            <String, dynamic>{'id': '$i', 'st': 'a', 'name': 'n$i'}
        ],
        const {'columnField': 'st', 'cardTitleField': 'name', 'pageSize': 5},
        onOpenRecord: (r) => opened = r,
      )));
      expect(find.text('n4'), findsOneWidget);
      expect(find.text('n5'), findsNothing);
      expect(find.text('5 of 7 shown'), findsOneWidget);
      await t.tap(find.text('n1'));
      expect(opened?['id'], '1');
    });

    testWidgets('openRecord=false makes cards inert', (t) async {
      Map<String, dynamic>? opened;
      await t.pumpWidget(_host(DynKanbanWidget(
        rows,
        const {
          'columnField': 'st',
          'cardTitleField': 'name',
          'openRecord': false
        },
        onOpenRecord: (r) => opened = r,
      )));
      await t.tap(find.text('A'));
      expect(opened, isNull);
    });
  });

  group('DynRecordTreeWidget', () {
    const cfg = {
      'nodeIdField': 'id',
      'nodeParentField': 'p',
      'nodeLabelField': 'l'
    };

    testWidgets('not configured / empty', (t) async {
      await t.pumpWidget(_host(const DynRecordTreeWidget([], {})));
      expect(find.textContaining('Choose the id, parent id'), findsOneWidget);
      await t.pumpWidget(_host(const DynRecordTreeWidget([], cfg)));
      expect(find.text('No records yet.'), findsOneWidget);
    });

    testWidgets('first two levels visible, third collapsed, toggle works',
        (t) async {
      final rows = [
        {'id': 'a', 'p': '', 'l': 'Root'},
        {'id': 'b', 'p': 'a', 'l': 'Child'},
        {'id': 'c', 'p': 'b', 'l': 'Grandchild'},
      ];
      await t.pumpWidget(_host(DynRecordTreeWidget(rows, cfg)));
      expect(find.text('Root'), findsOneWidget);
      expect(find.text('Child'), findsOneWidget);
      expect(find.text('Grandchild'), findsNothing);
      await t.tap(find.byIcon(Icons.chevron_right));
      await t.pump();
      expect(find.text('Grandchild'), findsOneWidget);
      await t.tap(find.byIcon(Icons.expand_more).first);
      await t.pump();
      expect(find.text('Child'), findsNothing);
    });

    testWidgets('orphans and loops go to the top level with a note', (t) async {
      final rows = [
        {'id': 'o', 'p': 'missing', 'l': 'Orphan'},
        {'id': 'x', 'p': 'y', 'l': 'LoopX'},
        {'id': 'y', 'p': 'x', 'l': 'LoopY'},
        {'id': 'x', 'p': '', 'l': 'dupe'},
      ];
      await t.pumpWidget(_host(DynRecordTreeWidget(rows, cfg)));
      expect(find.text('Orphan'), findsOneWidget);
      expect(find.text('LoopX'), findsOneWidget);
      expect(find.text('LoopY'), findsOneWidget);
      expect(find.text('dupe'), findsNothing);
      expect(find.textContaining('3 row(s) name a parent'), findsOneWidget);
    });

    testWidgets('tap on a label opens the record', (t) async {
      Map<String, dynamic>? opened;
      await t.pumpWidget(_host(DynRecordTreeWidget(
        const [
          {'id': 'a', 'p': '', 'l': 'Root'}
        ],
        cfg,
        onOpenRecord: (r) => opened = r,
      )));
      await t.tap(find.text('Root'));
      expect(opened?['id'], 'a');
    });
  });

  group('DynStepIndicatorWidget', () {
    testWidgets('not configured', (t) async {
      await t.pumpWidget(_host(const DynStepIndicatorWidget([], {})));
      expect(find.textContaining('Add the steps'), findsOneWidget);
    });

    testWidgets('typed steps, fixed current, states written out', (t) async {
      await t.pumpWidget(_host(const DynStepIndicatorWidget([], {
        'steps': 'new | New\nreview | In review\nfinal',
        'current': 'review'
      })));
      expect(find.text('In review'), findsOneWidget);
      expect(find.text('final'), findsOneWidget);
      expect(find.text('completed'), findsOneWidget);
      expect(find.text('current step'), findsOneWidget);
      expect(find.text('not reached'), findsOneWidget);
      expect(find.bySemanticsLabel('In review, current step'), findsOneWidget);
    });

    testWidgets('current from the first row column; matched by label',
        (t) async {
      await t.pumpWidget(_host(const DynStepIndicatorWidget([
        {'s': 'in review'}
      ], {
        'steps': 'a | Start\nb | In review',
        'currentField': 's',
        'orientation': 'vertical'
      })));
      expect(find.text('current step'), findsOneWidget);
      expect(find.text('completed'), findsOneWidget);
    });

    testWidgets('unknown current is reported', (t) async {
      await t.pumpWidget(_host(const DynStepIndicatorWidget(
          [], {'steps': 'a\nb', 'current': 'zzz'})));
      expect(
          find.textContaining('"zzz" is not one of the steps'), findsOneWidget);
      expect(find.text('not reached'), findsNWidgets(2));
    });

    testWidgets('steps from record type statuses, cancelling left out',
        (t) async {
      DynStatusSource.override = (_) async => _statuses;
      await t.pumpWidget(_host(const DynStepIndicatorWidget(
          [], {'entityType': 'work', 'current': 'doing'})));
      await t.pumpAndSettle();
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Lost'), findsNothing);
      expect(find.text('current step'), findsOneWidget);
    });

    testWidgets('record type without statuses', (t) async {
      DynStatusSource.override = (_) async => const [];
      await t.pumpWidget(
          _host(const DynStepIndicatorWidget([], {'entityType': 'empty'})));
      await t.pumpAndSettle();
      expect(
          find.text('This record type has no statuses yet.'), findsOneWidget);
    });
  });

  group('DynQrCodeWidget', () {
    testWidgets('not configured / no value', (t) async {
      await t.pumpWidget(_host(const DynQrCodeWidget([], {})));
      expect(find.textContaining('Enter the text or address'), findsOneWidget);
      await t.pumpWidget(_host(const DynQrCodeWidget([], {'textField': 'u'})));
      expect(find.textContaining('no value to encode'), findsOneWidget);
    });

    testWidgets('service ok → image with alt text, caption, text on request',
        (t) async {
      String? asked;
      DynBarcodeClient.override = (text) async {
        asked = text;
        return const DynBarcodeResult.ok(_svg);
      };
      await t.pumpWidget(_host(const DynQrCodeWidget([], {
        'text': 'https://x.test/a',
        'caption': 'Scan me',
        'showText': true
      })));
      await t.pumpAndSettle();
      expect(asked, 'https://x.test/a');
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(find.text('Scan me'), findsOneWidget);
      expect(find.text('https://x.test/a'), findsOneWidget);
      expect(
          find.bySemanticsLabel('QR code: https://x.test/a'), findsOneWidget);
    });

    testWidgets('text from the first row column', (t) async {
      String? asked;
      DynBarcodeClient.override = (text) async {
        asked = text;
        return const DynBarcodeResult.ok(_svg);
      };
      await t.pumpWidget(_host(const DynQrCodeWidget([
        {'url': 'abc'}
      ], {
        'textField': 'url'
      })));
      await t.pumpAndSettle();
      expect(asked, 'abc');
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(find.text('abc'),
          findsNothing); // showText off while the image is there
    });

    testWidgets('service unavailable → note and the text, no retry', (t) async {
      DynBarcodeClient.override =
          (_) async => const DynBarcodeResult.fail(DynBarcodeError.unavailable);
      await t.pumpWidget(_host(const DynQrCodeWidget([], {'text': 'hello'})));
      await t.pumpAndSettle();
      expect(find.byType(SvgPicture), findsNothing);
      expect(
          find.textContaining('code service is not available'), findsOneWidget);
      expect(find.text('hello'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('busy → retry draws the code', (t) async {
      var calls = 0;
      DynBarcodeClient.override = (_) async => ++calls == 1
          ? const DynBarcodeResult.fail(DynBarcodeError.busy)
          : const DynBarcodeResult.ok(_svg);
      await t.pumpWidget(_host(const DynQrCodeWidget([], {'text': 'hello'})));
      await t.pumpAndSettle();
      expect(find.textContaining('busy'), findsOneWidget);
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(find.byType(SvgPicture), findsOneWidget);
    });

    testWidgets('without a web origin the default client is unavailable',
        (t) async {
      InAppRoute.resetConfig();
      await t.pumpWidget(_host(const DynQrCodeWidget([], {'text': 'hello'})));
      await t.pumpAndSettle();
      expect(
          find.textContaining('code service is not available'), findsOneWidget);
    });
  });

  group('DynKitWidget wiring', () {
    test('handles the W3 types', () {
      for (final t in ['kanban', 'record_tree', 'step_indicator', 'qr_code']) {
        expect(DynKitWidget.handles(t), isTrue);
      }
    });

    testWidgets('builds each W3 type without throwing on empty data',
        (t) async {
      for (final type in [
        'kanban',
        'record_tree',
        'step_indicator',
        'qr_code'
      ]) {
        await t.pumpWidget(_host(DynKitWidget.build(
            type: type, rows: const [], config: const {}, hasSource: false)));
        expect(t.takeException(), isNull, reason: type);
      }
    });
  });
}
