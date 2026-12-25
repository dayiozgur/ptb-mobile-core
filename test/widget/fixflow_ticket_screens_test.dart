import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _MockStatus extends Mock implements FixflowStatusService {}

class _MockTickets extends Mock implements FixflowTicketService {}

class _MockConnectivity extends Mock implements ConnectivityService {}

class _MockWorkOrders extends Mock implements FixflowWorkOrderService {}

/// Widget tests for the FixFlow technician ticket list + detail screens.
/// Services are swapped through [FixflowServices.override]; the locator is
/// empty so `ffT` falls back to the English literals.
void main() {
  late _MockStatus status;
  late _MockTickets tickets;

  final catalog = FixflowStatusCatalog(const [
    FixflowStatus(code: 'open', name: 'Açık', colorHex: '#3B82F6', isInitial: true, sortOrder: 0),
    FixflowStatus(code: 'assigned', name: 'Atandı', colorHex: '#8B5CF6', sortOrder: 1),
    FixflowStatus(code: 'in_progress', name: 'Devam Ediyor', sortOrder: 2),
    FixflowStatus(code: 'resolved', name: 'Çözüldü', isFinal: true, sortOrder: 3),
    FixflowStatus(code: 'cancelled', name: 'İptal Edildi', isFinal: true, sortOrder: 6),
  ]);

  FixflowTicket ticket({String status = 'assigned', DateTime? due}) =>
      FixflowTicket(
        id: 'tk1',
        code: 'TKT-0007',
        subject: 'Chiller arızası',
        description: 'Basınç yüksek',
        status: status,
        priorityCode: 'high',
        priorityName: 'Yüksek',
        priorityColor: '#FD7E14',
        locationName: 'Kazan dairesi',
        assignedToName: 'Teknisyen Bir',
        dueDate: due,
      );

  Future<bool> anyRequest() => status.requestTransition(
        entityType: any(named: 'entityType'),
        entityId: any(named: 'entityId'),
        fromStatus: any(named: 'fromStatus'),
        toStatus: any(named: 'toStatus'),
        toStatusName: any(named: 'toStatusName'),
        comment: any(named: 'comment'),
        label: any(named: 'label'),
      );

  Future<FixflowWorklog> anyLabour() => tickets.addWorklog(
        entityType: any(named: 'entityType'),
        entityId: any(named: 'entityId'),
        minutes: any(named: 'minutes'),
        description: any(named: 'description'),
        workDate: any(named: 'workDate'),
        at: any(named: 'at'),
        id: any(named: 'id'),
      );

  setUpAll(() {
    registerFallbackValue(FixflowTicketScope.mine);
    registerFallbackValue(Uint8List(0));
  });

  setUp(() async {
    await sl.reset();
    status = _MockStatus();
    tickets = _MockTickets();
    FixflowServices.override(status: status, tickets: tickets);
    when(() => status.catalog(any())).thenAnswer((_) async => catalog);
    // Önbellek/geçmiş varsayılanları: önbellek yok, geçmiş boş.
    when(() => tickets.cachedTickets(
          scope: any(named: 'scope'),
          statuses: any(named: 'statuses'),
          orderByDue: any(named: 'orderByDue'),
        )).thenAnswer((_) async => null);
    when(() => tickets.cachedTicket(any())).thenAnswer((_) async => null);
    when(() => tickets.listStatusHistory(any()))
        .thenAnswer((_) async => const <FixflowStatusChange>[]);
  });

  tearDown(() async {
    FixflowServices.reset();
    await sl.reset();
  });

  group('FixflowTicketListScreen', () {
    testWidgets('varsayılan: bana atanan + açık durumlar; ad/renk katalogdan',
        (tester) async {
      when(() => tickets.listTickets(
            scope: any(named: 'scope'),
            statuses: any(named: 'statuses'),
            orderByDue: any(named: 'orderByDue'),
          )).thenAnswer((_) async => [
            ticket(due: DateTime.utc(2026, 11, 1)),
          ]);

      await tester.pumpWidget(MaterialApp(
        home: FixflowTicketListScreen(clock: () => DateTime.utc(2026, 11, 8)),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Chiller arızası'), findsOneWidget);
      expect(find.text('TKT-0007'), findsOneWidget);
      // Durum ADI (ham kod değil) — chip satırında da "Atandı" filtresi var.
      expect(find.text('Atandı'), findsWidgets);
      expect(find.text('assigned'), findsNothing);
      expect(find.text('Overdue · 01.11.2026'), findsOneWidget);

      verify(() => tickets.listTickets(
            scope: FixflowTicketScope.mine,
            statuses: ['open', 'assigned', 'in_progress'],
            orderByDue: false,
          )).called(1);
    });

    testWidgets('kapsam "My team" ve durum çipi yeniden yükler', (tester) async {
      when(() => tickets.listTickets(
            scope: any(named: 'scope'),
            statuses: any(named: 'statuses'),
            orderByDue: any(named: 'orderByDue'),
          )).thenAnswer((_) async => <FixflowTicket>[]);

      await tester.pumpWidget(const MaterialApp(home: FixflowTicketListScreen()));
      await tester.pumpAndSettle();
      expect(find.text('No tickets'), findsOneWidget);

      await tester.tap(find.text('My team'));
      await tester.pumpAndSettle();
      verify(() => tickets.listTickets(
            scope: FixflowTicketScope.team,
            statuses: ['open', 'assigned', 'in_progress'],
            orderByDue: false,
          )).called(1);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Çözüldü'));
      await tester.pumpAndSettle();
      verify(() => tickets.listTickets(
            scope: FixflowTicketScope.team,
            statuses: ['resolved'],
            orderByDue: false,
          )).called(1);
    });

    testWidgets('hata → yeniden dene', (tester) async {
      when(() => tickets.listTickets(
            scope: any(named: 'scope'),
            statuses: any(named: 'statuses'),
            orderByDue: any(named: 'orderByDue'),
          )).thenThrow(Exception('offline'));
      await tester.pumpWidget(const MaterialApp(home: FixflowTicketListScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Could not load'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('SLA modu: tüm açık biletler due_date sıralı', (tester) async {
      when(() => tickets.listTickets(
            scope: any(named: 'scope'),
            statuses: any(named: 'statuses'),
            orderByDue: any(named: 'orderByDue'),
          )).thenAnswer((_) async => <FixflowTicket>[]);
      await tester.pumpWidget(
          const MaterialApp(home: FixflowTicketListScreen(slaMode: true)));
      await tester.pumpAndSettle();
      expect(find.text('SLA tracking'), findsOneWidget);
      verify(() => tickets.listTickets(
            scope: FixflowTicketScope.all,
            statuses: ['open', 'assigned', 'in_progress'],
            orderByDue: true,
          )).called(1);
    });
  });

  group('çevrimdışı (önbellek, yazma yok)', () {
    final savedAt = DateTime.utc(2026, 11, 8, 9, 30);

    testWidgets('liste: ağ hatası → önbellekteki liste + uyarı bandı',
        (tester) async {
      when(() => tickets.listTickets(
            scope: any(named: 'scope'),
            statuses: any(named: 'statuses'),
            orderByDue: any(named: 'orderByDue'),
          )).thenThrow(Exception('no network'));
      when(() => tickets.cachedTickets(
            scope: any(named: 'scope'),
            statuses: any(named: 'statuses'),
            orderByDue: any(named: 'orderByDue'),
          )).thenAnswer((_) async => FixflowCached([ticket()], savedAt));

      await tester.pumpWidget(const MaterialApp(home: FixflowTicketListScreen()));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fixflow_offline_banner')), findsOneWidget);
      expect(find.text('Chiller arızası'), findsOneWidget);
      expect(find.text('Could not load'), findsNothing);
    });

    testWidgets('detay: ağ hatası → önbellek; yazma "çevrimdışı" mesajıyla durur',
        (tester) async {
      when(() => tickets.getTicket('tk1')).thenThrow(Exception('no network'));
      when(() => tickets.cachedTicket('tk1'))
          .thenAnswer((_) async => FixflowCached(ticket(), savedAt));

      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fixflow_offline_banner')), findsOneWidget);
      expect(find.text('Chiller arızası'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('fixflow_log_work')));
      await tester.tap(find.byKey(const Key('fixflow_log_work')));
      await tester.pumpAndSettle();
      expect(find.textContaining('You are offline'), findsOneWidget);
      verifyNever(anyLabour);
    });

    testWidgets('çevrimiçi görünen ekranda bağlantı yoksa geçiş yazılmaz',
        (tester) async {
      final conn = _MockConnectivity();
      when(() => conn.isOffline).thenReturn(false);
      sl.registerSingleton<ConnectivityService>(conn);
      when(() => tickets.getTicket('tk1')).thenAnswer((_) async => ticket());
      when(() => status.availableTransitions('ticket', 'assigned')).thenAnswer(
          (_) async => const [
                FixflowTransition(
                  id: 'tr1',
                  toStatus: FixflowStatus(code: 'in_progress', name: 'Devam Ediyor'),
                ),
              ]);
      when(() => tickets.listWorklogs('tk1'))
          .thenAnswer((_) async => const <FixflowWorklog>[]);
      when(() => tickets.listAttachments('tk1'))
          .thenAnswer((_) async => const <FixflowAttachment>[]);

      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();
      // Yükleme sonrası bağlantı koptu.
      when(() => conn.isOffline).thenReturn(true);
      await tester.tap(find.byKey(const Key('fixflow_change_status')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Devam Ediyor'));
      await tester.pumpAndSettle();

      expect(find.textContaining('You are offline'), findsOneWidget);
      verifyNever(anyRequest);
    });
  });

  group('FixflowTicketDetailScreen', () {
    testWidgets('durum zaman çizelgesi (katalogdan ad) + site', (tester) async {
      when(() => tickets.getTicket('tk1')).thenAnswer((_) async =>
          const FixflowTicket(
              id: 'tk1',
              subject: 'Chiller arızası',
              status: 'in_progress',
              siteName: 'Depo 3'));
      when(() => status.availableTransitions('ticket', 'in_progress'))
          .thenAnswer((_) async => const <FixflowTransition>[]);
      when(() => tickets.listWorklogs('tk1'))
          .thenAnswer((_) async => const <FixflowWorklog>[]);
      when(() => tickets.listAttachments('tk1'))
          .thenAnswer((_) async => const <FixflowAttachment>[]);
      when(() => tickets.listStatusHistory('tk1')).thenAnswer((_) async => [
            FixflowStatusChange(toStatus: 'open', at: DateTime.utc(2026, 11, 1)),
            FixflowStatusChange(
                fromStatus: 'open',
                toStatus: 'in_progress',
                reason: 'Yoldayım',
                at: DateTime.utc(2026, 11, 2)),
          ]);

      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.byKey(const Key('fixflow_history_row')).first, 200);

      expect(find.text('Depo 3'), findsOneWidget);
      expect(find.byKey(const Key('fixflow_history_row')), findsNWidgets(2));
      expect(find.text('Açık → Devam Ediyor'), findsOneWidget);
      expect(find.textContaining('Yoldayım'), findsOneWidget);
    });

    void stubDetail({
      required FixflowTicket t,
      List<FixflowTransition> transitions = const [],
    }) {
      when(() => tickets.getTicket('tk1')).thenAnswer((_) async => t);
      when(() => status.availableTransitions('ticket', t.status))
          .thenAnswer((_) async => transitions);
      when(() => tickets.listWorklogs('tk1')).thenAnswer((_) async => const [
            FixflowWorklog(id: 'w1', minutes: 90, description: 'Kontrol'),
          ]);
      when(() => tickets.listAttachments('tk1'))
          .thenAnswer((_) async => const <FixflowAttachment>[]);
    }

    const toInProgress = FixflowTransition(
      id: 'tr1',
      toStatus: FixflowStatus(code: 'in_progress', name: 'Devam Ediyor', sortOrder: 2),
    );
    const toResolved = FixflowTransition(
      id: 'tr2',
      toStatus: FixflowStatus(code: 'resolved', name: 'Çözüldü', isFinal: true, sortOrder: 3),
      requiresComment: true,
    );

    testWidgets('detay: "Parts & labour" bölümü bilet + atanan ile gömülür',
        (tester) async {
      final wo = _MockWorkOrders();
      FixflowServices.override(workOrders: wo);
      when(() => wo.load('tk1')).thenAnswer((_) async => const FixflowWorkOrderSnapshot(
            order: FixflowWorkOrder(
                id: 'w1', ticketId: 'tk1', currency: 'TRY', status: 'open'),
            lines: [
              FixflowWorkOrderLine(
                  id: 'l1',
                  workOrderId: 'w1',
                  lineType: 'part',
                  description: 'Filtre',
                  quantity: 1,
                  unitPrice: 10,
                  lineTotal: 12),
            ],
          ));
      when(() => wo.canManage()).thenAnswer((_) async => false);
      when(() => wo.userId).thenReturn('tech1');
      stubDetail(t: ticket());

      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fixflow_wo_section')), findsOneWidget);
      expect(find.text('Filtre'), findsOneWidget);
      // not the assignee (the fixture has no assigned_to id) and no manage right
      expect(find.byKey(const Key('fixflow_wo_add_line')), findsNothing);
    });

    testWidgets('detay: kayıtlı kopyada (önbellek) satır bölümü yok',
        (tester) async {
      final wo = _MockWorkOrders();
      FixflowServices.override(workOrders: wo);
      when(() => tickets.getTicket('tk1')).thenThrow(Exception('no network'));
      when(() => tickets.cachedTicket('tk1')).thenAnswer(
          (_) async => FixflowCached(ticket(), DateTime.utc(2026, 11, 8)));
      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fixflow_wo_section')), findsNothing);
      verifyNever(() => wo.load(any()));
    });

    testWidgets('detay alanları, efor toplamı ve aksiyonlar', (tester) async {
      stubDetail(t: ticket(), transitions: const [toInProgress, toResolved]);
      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();

      expect(find.text('TKT-0007'), findsOneWidget);
      expect(find.text('Chiller arızası'), findsOneWidget);
      expect(find.text('Atandı'), findsOneWidget);
      expect(find.text('Teknisyen Bir'), findsOneWidget);
      expect(find.text('Kazan dairesi'), findsOneWidget);
      expect(find.text('Total: 1 h 30 min'), findsOneWidget);
      expect(find.byKey(const Key('fixflow_change_status')), findsOneWidget);
      expect(find.byKey(const Key('fixflow_close_ticket')), findsOneWidget);
    });

    testWidgets('durum değiştir → yalnız status-transition EF üzerinden',
        (tester) async {
      stubDetail(t: ticket(), transitions: const [toInProgress, toResolved]);
      when(anyRequest).thenAnswer((_) async => false);

      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('fixflow_change_status')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Devam Ediyor'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('fixflow_transition_comment')), 'Başladım');
      await tester.tap(find.byKey(const Key('fixflow_transition_confirm')));
      await tester.pumpAndSettle();

      verify(() => status.requestTransition(
            entityType: 'ticket',
            entityId: 'tk1',
            fromStatus: 'assigned', // the status the person was looking at
            toStatus: 'in_progress',
            toStatusName: 'Devam Ediyor',
            comment: 'Başladım',
            label: 'TKT-0007',
          )).called(1);
      verify(() => tickets.getTicket('tk1')).called(2); // yeniden yüklendi
    });

    testWidgets('kapat: yorum zorunlu geçişte boş yorum engellenir',
        (tester) async {
      stubDetail(t: ticket(status: 'in_progress'), transitions: const [toResolved]);
      when(anyRequest).thenAnswer((_) async => false);

      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('fixflow_close_ticket')));
      await tester.pumpAndSettle();
      expect(find.text('Change status to "Çözüldü"?'), findsOneWidget);

      await tester.tap(find.byKey(const Key('fixflow_transition_confirm')));
      await tester.pumpAndSettle();
      expect(find.text('This change requires a comment.'), findsOneWidget);
      verifyNever(anyRequest);

      await tester.enterText(
          find.byKey(const Key('fixflow_transition_comment')), 'Valf değişti');
      await tester.tap(find.byKey(const Key('fixflow_transition_confirm')));
      await tester.pumpAndSettle();
      verify(() => status.requestTransition(
            entityType: 'ticket',
            entityId: 'tk1',
            fromStatus: 'in_progress',
            toStatus: 'resolved',
            toStatusName: 'Çözüldü',
            comment: 'Valf değişti',
            label: 'TKT-0007',
          )).called(1);
    });

    testWidgets('EF reddi kullanıcıya gösterilir', (tester) async {
      stubDetail(t: ticket(), transitions: const [toInProgress]);
      when(anyRequest)
          .thenThrow(const FixflowTransitionException('ERR_FORBIDDEN', 'no'));

      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('fixflow_change_status')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Devam Ediyor'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('fixflow_transition_confirm')));
      await tester.pumpAndSettle();
      expect(find.text('You are not allowed to make this change.'),
          findsOneWidget);
    });

    testWidgets('final durumda aksiyon yok', (tester) async {
      stubDetail(t: ticket(status: 'resolved'));
      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fixflow_change_status')), findsNothing);
      expect(find.byKey(const Key('fixflow_close_ticket')), findsNothing);
      expect(find.text('No status change is available to you.'), findsNothing);
    });

    testWidgets('efor kaydı ekle', (tester) async {
      stubDetail(t: ticket());
      when(anyLabour).thenAnswer(
          (_) async => const FixflowWorklog(id: 'w2', minutes: 30));

      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('fixflow_log_work')));
      await tester.tap(find.byKey(const Key('fixflow_log_work')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('fixflow_worklog_minutes')), '30');
      await tester.enterText(
          find.byKey(const Key('fixflow_worklog_desc')), 'Filtre temizliği');
      await tester.tap(find.byKey(const Key('fixflow_worklog_save')));
      await tester.pumpAndSettle();

      // The day of the work and the time it was entered go with it.
      final sent = verify(() => tickets.addWorklog(
            entityType: 'ticket',
            entityId: 'tk1',
            minutes: 30,
            description: 'Filtre temizliği',
            workDate: captureAny(named: 'workDate'),
            at: captureAny(named: 'at', that: isNotNull),
            id: any(named: 'id', that: isNotNull),
          ))
        ..called(1);
      expect(AppClock.ymd(sent.captured[1] as DateTime),
          (sent.captured[0] as DateTime).toIso8601String().substring(0, 10));
    });

    testWidgets('fotoğraf ekle (enjekte seçici) → uploadAttachment',
        (tester) async {
      stubDetail(t: ticket());
      when(() => tickets.uploadAttachment(
            entityType: any(named: 'entityType'),
            entityId: any(named: 'entityId'),
            bytes: any(named: 'bytes'),
            fileName: any(named: 'fileName'),
            mimeType: any(named: 'mimeType'),
            at: any(named: 'at'),
            id: any(named: 'id'),
          )).thenAnswer((_) async => const FixflowAttachment(
          id: 'a1', fileName: 'p.jpg', filePath: 'x', mimeType: 'image/jpeg'));

      await tester.pumpWidget(MaterialApp(
        home: FixflowTicketDetailScreen(
          ticketId: 'tk1',
          photoPicker: (source) async {
            expect(source, ImageSource.camera);
            return (
              bytes: Uint8List.fromList([1, 2]),
              name: 'p.jpg',
              mimeType: 'image/jpeg',
            );
          },
        ),
      ));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('fixflow_add_photo')));
      await tester.pumpAndSettle(); // the new "Parts & labour" section made the page taller
      await tester.tap(find.byKey(const Key('fixflow_add_photo')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take photo'));
      await tester.pumpAndSettle();

      verify(() => tickets.uploadAttachment(
            entityType: 'ticket',
            entityId: 'tk1',
            bytes: any(named: 'bytes', that: equals([1, 2])),
            fileName: 'p.jpg',
            mimeType: 'image/jpeg',
            at: any(named: 'at', that: isNotNull),
            id: any(named: 'id', that: isNotNull),
          )).called(1);
      verify(() => tickets.listAttachments('tk1')).called(2);
    });

    testWidgets('bilet yok → bulunamadı', (tester) async {
      when(() => tickets.getTicket('tk1')).thenAnswer((_) async => null);
      await tester.pumpWidget(const MaterialApp(
          home: FixflowTicketDetailScreen(ticketId: 'tk1')));
      await tester.pumpAndSettle();
      expect(find.text('Ticket not found'), findsOneWidget);
    });
  });

  group('fixflowResolve', () {
    MenuItem item(String path) => MenuItem(itemKey: path, title: '', path: path);

    test('FixFlow menü yolları ekrana çözülür; entity yolları çekirdeğe kalır',
        () {
      expect(fixflowResolve(item('/fixflow')), isA<FixflowDashboardScreen>());
      expect(fixflowResolve(item('/fixflow/tickets')),
          isA<FixflowTicketListScreen>());
      expect(fixflowResolve(item('/fixflow/work-requests')),
          isA<FixflowWorkRequestListScreen>());
      expect(fixflowResolve(item('/fixflow/maintenance')),
          isA<FixflowMaintenanceListScreen>());
      expect(fixflowResolve(item('/fixflow/approvals')),
          isA<ApprovalsInboxScreen>());
      final sla = fixflowResolve(item('/fixflow/sla'));
      expect(sla, isA<FixflowTicketListScreen>());
      expect((sla! as FixflowTicketListScreen).slaMode, isTrue);
      final detail = fixflowResolve(item('/fixflow/tickets/TKT-0007'));
      expect((detail! as FixflowTicketDetailScreen).ticketId, 'TKT-0007');
      final job = fixflowResolve(item('/fixflow/maintenance/M-1?x=1'));
      expect((job! as FixflowJobScreen).entityType, 'maintenance');
      expect((job as FixflowJobScreen).id, 'M-1');
      expect(fixflowResolve(item('/fixflow/maintenance/create')), isNull);

      expect(fixflowResolve(item('/fixflow/entities/patent')), isNull);
      expect(fixflowResolve(item('/fixflow/reports')), isNull);
      expect(fixflowResolve(item('/crm/contacts')), isNull);
    });

    test('registerFixflowScreens → ScreenResolver.hasScreen', () {
      ScreenResolver.reset();
      registerFixflowScreens();
      expect(ScreenResolver.hasScreen('/fixflow/tickets'), isTrue);
      expect(ScreenResolver.hasScreen('/fixflow/approvals'), isTrue);
    });
  });
}
