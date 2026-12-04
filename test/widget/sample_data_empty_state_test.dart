import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _MockStatus extends Mock implements FixflowStatusService {}

class _MockTickets extends Mock implements FixflowTicketService {}

class _MockWr extends Mock implements FixflowWorkRequestService {}

class _Loc implements LocalizationService {
  _Loc(this.table);
  final Map<String, String> table;
  @override
  String translate(String key, {Map<String, dynamic>? params}) =>
      table[key] ?? key;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// MB-09: an empty FixFlow list shows a read-only pointer to the web
/// "Örnek veriyle dene" offer (no action button); lists render rows shaped
/// like the sample set (null assignee / resolution, resolved + closed, ...).
void main() {
  late _MockStatus status;
  late _MockTickets tickets;
  late _MockWr wr;

  final catalog = FixflowStatusCatalog(const [
    FixflowStatus(code: 'open', name: 'Açık', isInitial: true, sortOrder: 0),
    FixflowStatus(code: 'assigned', name: 'Atandı', sortOrder: 1),
    FixflowStatus(code: 'in_progress', name: 'Devam Ediyor', sortOrder: 2),
    FixflowStatus(code: 'resolved', name: 'Çözüldü', isFinal: true, sortOrder: 3),
    FixflowStatus(code: 'closed', name: 'Kapandı', isFinal: true, sortOrder: 4),
  ]);

  setUpAll(() => registerFallbackValue(FixflowTicketScope.mine));

  setUp(() async {
    await sl.reset();
    status = _MockStatus();
    tickets = _MockTickets();
    wr = _MockWr();
    FixflowServices.override(
        status: status, tickets: tickets, workRequests: wr);
    when(() => status.catalog(any())).thenAnswer((_) async => catalog);
    when(() => tickets.cachedTickets(
          scope: any(named: 'scope'),
          statuses: any(named: 'statuses'),
          orderByDue: any(named: 'orderByDue'),
        )).thenAnswer((_) async => null);
  });

  tearDown(() async {
    FixflowServices.reset();
    await sl.reset();
  });

  void stubTickets(List<FixflowTicket> rows) =>
      when(() => tickets.listTickets(
            scope: any(named: 'scope'),
            statuses: any(named: 'statuses'),
            orderByDue: any(named: 'orderByDue'),
          )).thenAnswer((_) async => rows);

  testWidgets('empty ticket list: hint, built-in text, no action button',
      (tester) async {
    stubTickets(const []);
    await tester.pumpWidget(
        const MaterialApp(home: FixflowTicketListScreen()));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('sample-data-hint')), findsOneWidget);
    expect(find.textContaining('Try with sample data'), findsOneWidget);
    // Read-only: the hint adds no button.
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('sample-data-hint')),
            matching: find.byType(ButtonStyleButton)),
        findsNothing);
    expect(find.byType(ElevatedButton), findsNothing);
  });

  testWidgets('hint text comes from the dotted keyword when live',
      (tester) async {
    sl.registerSingleton<LocalizationService>(_Loc({
      'sample_data.mobile.hint':
          'Örnek veriyle dene: yönetici web uygulamasında ekler.',
    }));
    stubTickets(const []);
    await tester.pumpWidget(
        const MaterialApp(home: FixflowTicketListScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Örnek veriyle dene: yönetici web uygulamasında ekler.'),
        findsOneWidget);
  });

  testWidgets('empty work request list shows the hint', (tester) async {
    when(() => wr.listWorkRequests(
          mineOnly: any(named: 'mineOnly'),
          statuses: any(named: 'statuses'),
        )).thenAnswer((_) async => const []);
    await tester.pumpWidget(
        const MaterialApp(home: FixflowWorkRequestListScreen()));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sample-data-hint')), findsOneWidget);
  });

  testWidgets('non-empty list: no hint; sample-shaped rows render',
      (tester) async {
    // Sample set: "open" has no assignee; resolved/closed carry a resolution.
    stubTickets([
      const FixflowTicket(
          id: '00000000-0000-4000-8000-000000000001',
          code: 'TKT-0001',
          subject: 'Sample open ticket',
          status: 'open'),
      FixflowTicket(
          id: '00000000-0000-4000-8000-000000000002',
          code: 'TKT-0002',
          subject: 'Sample resolved ticket',
          status: 'resolved',
          assignedToName: 'Admin',
          dueDate: DateTime.utc(2026, 12, 3)),
      const FixflowTicket(
          id: '00000000-0000-4000-8000-000000000003',
          subject: 'No code at all',
          status: 'unknown_future_status'),
    ]);
    await tester.pumpWidget(MaterialApp(
        home: FixflowTicketListScreen(
            initialScope: FixflowTicketScope.all,
            clock: () => DateTime.utc(2026, 12, 4))));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Sample open ticket'), findsOneWidget);
    expect(find.text('No code at all'), findsOneWidget);
    expect(find.byKey(const ValueKey('sample-data-hint')), findsNothing);
  });
}
