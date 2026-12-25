import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show ImageSource;
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _MockStatus extends Mock implements FixflowStatusService {}

class _MockTickets extends Mock implements FixflowTicketService {}

class _MockJobs extends Mock implements FixflowJobService {}

class _MockSheets extends Mock implements FixflowWorkOrderService {}

class _MockWrites extends Mock implements FixflowJobWrites {}

class _MockRealtime extends Mock implements RealtimeService {}

class _FakeSubscription extends Fake implements RealtimeSubscription {
  @override
  String get id => 'sub';
}

/// The page of one job, here a maintenance. Test data is tagged `[AI-TEST]`.
void main() {
  late _MockStatus status;
  late _MockTickets tickets;
  late _MockJobs jobs;
  late _MockSheets sheets;
  late _MockWrites writes;

  /// What the server says now; a test changes it while the page is open.
  late FixflowJobDetail server;
  late List<PendingOperation> waiting;

  const maintenance = FixflowConstants.maintenanceEntity;

  FixflowJobDetail detail({
    String status = 'scheduled',
    String title = '[AI-TEST] change the filter',
    bool mine = true,
    DateTime? start,
    DateTime? savedAt,
  }) =>
      FixflowJobDetail(
        job: FixflowJob(
          entityType: maintenance,
          id: 'm1',
          code: 'MNT-7',
          title: title,
          description: '[AI-TEST] cold room 2',
          status: status,
          siteId: 's1',
          start: start,
        ),
        isMine: mine,
        savedAt: savedAt,
      );

  const place = FixflowPlace(
    id: 's1',
    name: 'Store 12',
    address: 'Main street 1, Izmir',
    latitude: 38.4,
    longitude: 27.1,
    contactName: 'Ayse',
    contactPhone: '+90 532 000 00 00',
  );

  FixflowTransition step(String to, String name,
          {bool last = false, bool form = false}) =>
      FixflowTransition(
        id: to,
        toStatus: FixflowStatus(code: to, name: name, isFinal: last),
        requiresForm: form,
      );

  /// The steps from each status; null = the server cannot be asked.
  late Map<String, List<FixflowTransition>?> steps;

  Future<bool> anyRequest() => status.requestTransition(
        entityType: any(named: 'entityType'),
        entityId: any(named: 'entityId'),
        fromStatus: any(named: 'fromStatus'),
        toStatus: any(named: 'toStatus'),
        toStatusName: any(named: 'toStatusName'),
        comment: any(named: 'comment'),
        label: any(named: 'label'),
      );

  setUpAll(() => registerFallbackValue(Uint8List(0)));

  setUp(() async {
    await sl.reset();
    AppClock.setZone('Europe/Istanbul');
    status = _MockStatus();
    tickets = _MockTickets();
    jobs = _MockJobs();
    sheets = _MockSheets();
    writes = _MockWrites();
    FixflowServices.override(
        status: status,
        tickets: tickets,
        jobs: jobs,
        workOrders: sheets,
        writes: writes);
    server = detail();
    waiting = [];
    steps = {
      'scheduled': [step('in_progress', 'In progress')],
      'in_progress': [step('completed', 'Completed', last: true)],
    };
    when(() => jobs.read(maintenance, 'm1')).thenAnswer((_) async => server);
    when(() => jobs.placeOf('s1')).thenAnswer((_) async => place);
    when(() => status.catalog(maintenance))
        .thenAnswer((_) async => FixflowStatusCatalog(const [
              FixflowStatus(code: 'scheduled', name: 'Planned'),
              FixflowStatus(code: 'in_progress', name: 'In progress'),
              FixflowStatus(
                  code: 'completed', name: 'Completed', isFinal: true),
            ]));
    when(() => status.availableTransitions(maintenance, any())).thenAnswer(
        (i) async =>
            steps[i.positionalArguments[1]] ?? (throw StateError('no answer')));
    when(() => status.pendingTransitions('m1')).thenAnswer((_) async => [
          for (final op in waiting)
            if (op.entityType == kFixflowTransitionOpType) op,
        ]);
    when(() => writes.canHold).thenReturn(true);
    when(() => writes.waiting(maintenance, 'm1'))
        .thenAnswer((_) async => List.of(waiting));
    when(() => tickets.listWorklogs('m1', entityType: maintenance))
        .thenAnswer((_) async => const []);
    when(() => tickets.listAttachments('m1', entityType: maintenance))
        .thenAnswer((_) async => const []);
    when(() => tickets.listStatusHistory('m1'))
        .thenAnswer((_) async => const []);
    when(() => sheets.load('m1', entityType: maintenance))
        .thenAnswer((_) async => null);
    when(() => sheets.canManage()).thenAnswer((_) async => false);
    when(() => sheets.userId).thenReturn('me');
  });

  tearDown(() async {
    FixflowServices.reset();
    AppClock.setZone(null);
    await sl.reset();
  });

  Future<void> show(WidgetTester tester, {FixflowPhotoPicker? picker}) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: FixflowJobScreen(
          entityType: maintenance, id: 'm1', photoPicker: picker),
    ));
    await tester.pumpAndSettle();
  }

  PendingOperation held(String kind, String id,
          {Map<String, dynamic> data = const {}, String? typed}) =>
      PendingOperation(
        id: id,
        type: PendingOperationType.create,
        entityType: kind,
        entityId: 'm1',
        data: data,
        typed: typed,
        createdAt: DateTime.utc(2026, 12, 25, 21, 30),
      );

  Future<void> choose(WidgetTester tester, String name,
      {String comment = ''}) async {
    await tester.tap(find.byKey(const Key('fixflow_change_status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(name).last);
    await tester.pumpAndSettle();
    if (comment.isNotEmpty) {
      await tester.enterText(
          find.byKey(const Key('fixflow_transition_comment')), comment);
    }
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('fixflow_transition_confirm')));
    await tester.pumpAndSettle();
  }

  group('what is to be done and where', () {
    testWidgets('a maintenance: text, status, place, contact, planned time',
        (tester) async {
      // 22:30 UTC on the 25th is 01:30 on the 26th in the workspace.
      server = detail(start: DateTime.utc(2026, 12, 25, 22, 30));
      await show(tester);
      expect(find.text('MNT-7'), findsOneWidget);
      expect(find.text('[AI-TEST] change the filter'), findsOneWidget);
      expect(find.text('[AI-TEST] cold room 2'), findsOneWidget);
      expect(find.text('Planned'), findsWidgets);
      expect(find.text('Store 12'), findsOneWidget);
      expect(find.text('Main street 1, Izmir'), findsOneWidget);
      expect(find.text('Ayse · +90 532 000 00 00'), findsOneWidget);
      expect(find.text('26.12.2026 01:30'), findsOneWidget);
      expect(find.byKey(const Key('fixflow_wo_section')), findsOneWidget);
    });

    group('one tap', () {
      const apps = MethodChannel('plugins.flutter.io/url_launcher');
      late List<String> opened;
      late bool there;
      setUp(() {
        opened = [];
        there = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(apps, (call) async {
          if (call.method == 'launch') {
            opened.add((call.arguments as Map)['url'] as String);
          }
          return there;
        });
      });

      testWidgets('opens the map app at the place', (tester) async {
        await show(tester);
        await tester.tap(find.byTooltip('Open in the map app'));
        await tester.pumpAndSettle();
        expect(opened, ['${place.mapUri}']);
        expect(opened.single, contains('38.4,27.1'));
      });

      testWidgets('calls the contact', (tester) async {
        await show(tester);
        await tester.tap(find.byTooltip('Call Ayse'));
        await tester.pumpAndSettle();
        expect(opened, ['tel:+905320000000']);
      });

      testWidgets('without such an app it is said', (tester) async {
        there = false;
        await show(tester);
        await tester.tap(find.byTooltip('Call Ayse'));
        await tester.pumpAndSettle();
        expect(find.text('There is no app on this phone for that.'),
            findsOneWidget);
      });
    });

    testWidgets('no place and no number: no dead button', (tester) async {
      when(() => jobs.placeOf('s1')).thenAnswer((_) async => const FixflowPlace(
          id: 's1', name: 'Store 12', contactName: 'Ayse'));
      await show(tester);
      expect(find.text('Store 12'), findsOneWidget);
      expect(find.text('Ayse'), findsOneWidget);
      expect(find.byKey(const Key('fixflow_open_map')), findsNothing);
      expect(find.byKey(const Key('fixflow_call')), findsNothing);
    });
  });

  group('the steps of the server', () {
    testWidgets('a step that needs a form is shown, with the reason',
        (tester) async {
      steps['scheduled'] = [
        step('completed', 'Completed', last: true, form: true),
      ];
      await show(tester);
      // Not offered as the quick way to finish.
      expect(find.byKey(const Key('fixflow_close_ticket')), findsNothing);
      await tester.tap(find.byKey(const Key('fixflow_change_status')));
      await tester.pumpAndSettle();
      expect(find.textContaining('A form has to be filled in'), findsOneWidget);
      await tester.tap(find.text('Completed').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fixflow_transition_confirm')), findsNothing);
    });

    testWidgets('not known is not "none"', (tester) async {
      steps['scheduled'] = null;
      await show(tester);
      expect(find.text('The possible status changes could not be read.'),
          findsOneWidget);
      expect(find.text('No status change is available to you.'), findsNothing);
      steps['scheduled'] = [];
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(
          find.text('No status change is available to you.'), findsOneWidget);
    });

    testWidgets('refused: the reason, what was typed, and the job as it is',
        (tester) async {
      await show(tester);
      when(anyRequest).thenAnswer((_) async {
        server = detail(status: 'in_progress'); // somebody was faster
        throw const FixflowTransitionException('ERR_STATUS_CHANGED', 'x');
      });
      await choose(tester, 'In progress', comment: '[AI-TEST] on my way');
      await confirm(tester);
      expect(find.textContaining('Somebody else changed the status meanwhile'),
          findsOneWidget);
      expect(find.text('[AI-TEST] on my way'), findsOneWidget);
      expect(find.byKey(const Key('refused_now_copy')), findsOneWidget);
      await tester.tap(find.byKey(const Key('refused_now_close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fixflow_close_ticket')), findsOneWidget);
    });

    for (final (code, text) in [
      ('ERR_FORM_REQUIRED', 'A form has to be filled in'),
      ('ERR_INVALID_TRANSITION', 'not possible from the current status'),
      ('ERR_NOT_FOUND', 'The job is not there any more'),
      ('ERR_INTERNAL', 'Status could not be changed: broken'),
    ]) {
      testWidgets('$code in plain words', (tester) async {
        await show(tester);
        when(anyRequest).thenThrow(FixflowTransitionException(code, 'broken'));
        await choose(tester, 'In progress');
        await confirm(tester);
        expect(find.textContaining(text), findsOneWidget);
        expect(find.textContaining('ERR_'), findsNothing);
      });
    }
  });

  group('two phones on one job', () {
    late void Function() somebodyWrote;
    String? listensTo;

    setUp(() {
      final live = _MockRealtime();
      when(() => live.subscribe<Map<String, dynamic>>(
            table: any(named: 'table'),
            filter: any(named: 'filter'),
            channelKey: any(named: 'channelKey'),
            fromJson: any(named: 'fromJson'),
            onChange: any(named: 'onChange'),
          )).thenAnswer((i) {
        listensTo = '${i.namedArguments[#table]} ${i.namedArguments[#filter]}';
        final tell = i.namedArguments[#onChange] as void Function(
            RealtimeChange<Map<String, dynamic>>);
        somebodyWrote = () => tell(RealtimeChange(
            eventType: RealtimeEventType.update, table: 'maintenances'));
        return _FakeSubscription();
      });
      when(() => live.unsubscribe(any())).thenAnswer((_) async {});
      sl.registerSingleton<RealtimeService>(live);
    });

    Future<void> hear(WidgetTester tester) async {
      somebodyWrote();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    testWidgets('the second one hears what changed', (tester) async {
      await show(tester);
      expect(listensTo, 'maintenances id=eq.m1');
      server = detail(status: 'in_progress');
      await hear(tester);
      expect(
          find.text('Somebody else changed this job: Planned → In progress.'),
          findsOneWidget);
      expect(find.byKey(const Key('fixflow_close_ticket')), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fixflow_job_changed')), findsNothing);

      server = detail(
          status: 'in_progress', mine: false, start: DateTime.utc(2026, 12, 27));
      await hear(tester);
      expect(find.textContaining('it is not yours any more, the time'),
          findsOneWidget);
    });

    testWidgets('a row that says the same is no news', (tester) async {
      await show(tester);
      await hear(tester);
      expect(find.byKey(const Key('fixflow_job_changed')), findsNothing);
    });

    testWidgets('what this phone did itself is no news', (tester) async {
      await show(tester);
      when(anyRequest).thenAnswer((_) async {
        server = detail(status: 'in_progress');
        return false;
      });
      await choose(tester, 'In progress');
      await confirm(tester);
      await hear(tester);
      expect(find.text('Status updated: In progress'), findsOneWidget);
      expect(find.byKey(const Key('fixflow_job_changed')), findsNothing);
    });

    testWidgets('a change under an open form: nothing is lost, and the step '
        'names the status the person decided on', (tester) async {
      await show(tester);
      when(anyRequest).thenAnswer((_) async => false);
      await choose(tester, 'In progress', comment: '[AI-TEST] half typed');
      server = detail(status: 'completed');
      await hear(tester);
      expect(find.text('[AI-TEST] half typed'), findsOneWidget);
      await confirm(tester);
      verify(() => status.requestTransition(
            entityType: maintenance,
            entityId: 'm1',
            fromStatus: 'scheduled',
            toStatus: 'in_progress',
            toStatusName: 'In progress',
            comment: '[AI-TEST] half typed',
            label: 'MNT-7',
          )).called(1);
    });
  });

  testWidgets('a phone that comes out of the pocket asks again',
      (tester) async {
    await show(tester);
    server = detail(title: '[AI-TEST] and the belt');
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(find.text('[AI-TEST] and the belt'), findsOneWidget);
  });

  group('without a connection', () {
    testWidgets('the age of the answer; nothing says "none"', (tester) async {
      server = detail(savedAt: DateTime.utc(2026, 12, 25, 5));
      await show(tester);
      expect(find.textContaining('Saved on this phone 25.12.2026 08:00'),
          findsOneWidget);
      // The sheet, the work log, the photos, the history.
      expect(find.text('This is shown when there is a connection.'),
          findsNWidgets(4));
      expect(find.text('No attachments.'), findsNothing);
      expect(find.text('No work logged yet.'), findsNothing);
      verifyNever(() => tickets.listAttachments(any(),
          entityType: any(named: 'entityType')));
    });

    testWidgets('what was read before the connection went stays',
        (tester) async {
      when(() => tickets.listWorklogs('m1', entityType: maintenance))
          .thenAnswer((_) async => const [
                FixflowWorklog(id: 'w', minutes: 25, description: '[AI-TEST] x'),
              ]);
      await show(tester);
      server = detail(savedAt: DateTime.utc(2026, 12, 25, 5));
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('Total: 25 min'), findsOneWidget);
    });

    testWidgets('what waits is shown where it belongs', (tester) async {
      waiting = [
        held(kFixflowTransitionOpType, 'a',
            data: {'toStatus': 'in_progress', 'toStatusName': 'In progress'}),
        held(kFixflowWorklogOpType, 'b', typed: '20 min'),
        held(kFixflowLineOpType, 'c', typed: '[AI-TEST] fuse'),
        held(kFixflowPhotoOpType, 'd', data: {'fileName': 'plate.jpg'}),
      ];
      server = detail(savedAt: DateTime.utc(2026, 12, 25, 5));
      await show(tester);
      expect(find.text('Waiting to be sent: status change to "In progress".'),
          findsOneWidget);
      for (final (id, text) in [
        ('b', '20 min'),
        ('c', '[AI-TEST] fuse'),
        ('d', 'plate.jpg'),
      ]) {
        expect(
            find.descendant(
                of: find.byKey(ValueKey('fixflow_waiting_$id')),
                matching: find.text(text)),
            findsOneWidget);
      }
      expect(find.byKey(const ValueKey('fixflow_waiting_a')), findsNothing);
      // Entered at 00:30 of the next day in the zone of the workspace.
      expect(find.textContaining('26.12.2026 00:30'), findsNWidgets(3));
      // The next step starts where the waiting one ends.
      expect(find.byKey(const Key('fixflow_close_ticket')), findsOneWidget);
    });
  });

  testWidgets('a part that cannot be read does not look empty',
      (tester) async {
    when(() => tickets.listAttachments('m1', entityType: maintenance))
        .thenThrow(StateError('x'));
    await show(tester);
    expect(find.text('This could not be read.'), findsOneWidget);
    expect(find.text('No attachments.'), findsNothing);
    expect(find.text('No work logged yet.'), findsOneWidget);
  });

  testWidgets('a refresh that fails keeps the job and says so',
      (tester) async {
    await show(tester);
    when(() => jobs.read(maintenance, 'm1')).thenThrow(StateError('x'));
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('[AI-TEST] change the filter'), findsOneWidget);
    expect(find.textContaining('could not be refreshed'), findsOneWidget);
  });

  group('photo', () {
    testWidgets('goes to the job it was taken for', (tester) async {
      when(() => writes.addPhoto(
            entityType: any(named: 'entityType'),
            id: any(named: 'id'),
            bytes: any(named: 'bytes'),
            fileName: any(named: 'fileName'),
            mimeType: any(named: 'mimeType'),
            code: any(named: 'code'),
          )).thenAnswer((_) async => false);
      await show(tester,
          picker: (source) async => (
                bytes: Uint8List.fromList([1, 2]),
                name: 'plate.jpg',
                mimeType: 'image/jpeg',
              ));
      await tester.ensureVisible(find.byKey(const Key('fixflow_add_photo')));
      await tester.tap(find.byKey(const Key('fixflow_add_photo')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take photo'));
      await tester.pumpAndSettle();
      verify(() => writes.addPhoto(
            entityType: maintenance,
            id: 'm1',
            bytes: any(named: 'bytes', that: equals([1, 2])),
            fileName: 'plate.jpg',
            mimeType: 'image/jpeg',
            code: 'MNT-7',
          )).called(1);
      expect(find.text('Photo attached.'), findsOneWidget);
    });

    test('is made smaller before the app holds it', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      Map<Object?, Object?>? asked;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/image_picker'),
              (call) async {
        asked = call.arguments as Map<Object?, Object?>;
        return null;
      });
      expect(await fixflowPickPhoto(ImageSource.camera), isNull);
      expect(asked!['maxWidth'], 1600);
      expect(asked!['maxHeight'], 1600);
      expect(asked!['imageQuality'], 80);
    });
  });

  for (final (width, scale) in [(390.0, 1.0), (320.0, 2.0)]) {
    testWidgets('$width wide, text x$scale: nothing cut, every button is large '
        'enough and has a name', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 5000);
      addTearDown(tester.view.reset);
      final semantics = tester.ensureSemantics();
      when(() => sheets.load('m1', entityType: maintenance))
          .thenAnswer((_) async => const FixflowWorkOrderSnapshot(
                order: FixflowWorkOrder(
                    id: 'w1',
                    ticketId: null,
                    currency: 'TRY',
                    status: 'open'),
                lines: [
                  FixflowWorkOrderLine(
                      id: 'l1',
                      workOrderId: 'w1',
                      lineType: 'part',
                      description: '[AI-TEST] a filter with a long name',
                      quantity: 1000,
                      unitPrice: 1234.5,
                      lineTotal: 1481400,
                      createdBy: 'me'),
                ],
              ));
      when(() => sheets.canManage()).thenAnswer((_) async => true);
      waiting = [held(kFixflowWorklogOpType, 'b', typed: '20 min')];
      await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
        home: MediaQuery.withClampedTextScaling(
          minScaleFactor: scale,
          maxScaleFactor: scale,
          child: const FixflowJobScreen(entityType: maintenance, id: 'm1'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
    });
  }
}
