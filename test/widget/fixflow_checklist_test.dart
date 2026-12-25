import 'package:flutter/material.dart' hide FormField;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _MockForms extends Mock implements FormTemplateService {}

class _MockData extends Mock implements EntityDataService {}

class _MockWrites extends Mock implements FixflowJobWrites {}

class _MockStatus extends Mock implements FixflowStatusService {}

class _MockTickets extends Mock implements FixflowTicketService {}

class _MockJobs extends Mock implements FixflowJobService {}

class _MockSheets extends Mock implements FixflowWorkOrderService {}

/// The checklist of a maintenance on the phone.
void main() {
  late _MockForms forms;
  late _MockData data;
  late _MockWrites writes;
  late _MockJobs jobs;
  late List<PendingOperation> waiting;
  RecordFormAnswer? stored;

  const maintenance = FixflowConstants.maintenanceEntity;

  FormTemplate form() => FormTemplate.fromJson(const {
        'id': 'form-1',
        'code': 'c',
        'name': '[AI-TEST] yearly check',
        'form_sections': [
          {
            'id': 's',
            'code': 'main',
            'title': 'Belt',
            'form_fields': [
              {
                'id': 'f1',
                'code': 'belt',
                'label': 'State of the belt',
                'field_type': 'text',
                'is_required': true,
                'sort_order': 1,
              },
              {
                'id': 'f2',
                'code': 'photo',
                'label': 'Picture',
                'field_type': 'image',
                'sort_order': 2,
              },
            ],
          },
        ],
      });

  FixflowJobDetail job({String? formId = 'form-1', DateTime? savedAt}) {
    final m = FixflowMaintenance.fromJson({
      'id': 'm1',
      'code': 'MNT-7',
      'name': '[AI-TEST] cold room',
      'status': 'scheduled',
      'pm_plan_id': 'p1',
      'metadata': {'checklist_template_id': formId},
    });
    return FixflowJobDetail(
        job: FixflowJob.ofMaintenance(m),
        maintenance: m,
        isMine: true,
        savedAt: savedAt);
  }

  Future<bool> anyFill() => writes.fillForm(
        entityType: any(named: 'entityType'),
        id: any(named: 'id'),
        templateId: any(named: 'templateId'),
        values: any(named: 'values'),
        typed: any(named: 'typed'),
        code: any(named: 'code'),
      );

  setUp(() async {
    await sl.reset();
    AppClock.setZone('Europe/Istanbul');
    forms = _MockForms();
    data = _MockData();
    writes = _MockWrites();
    jobs = _MockJobs();
    waiting = [];
    stored = null;
    final status = _MockStatus();
    final tickets = _MockTickets();
    final sheets = _MockSheets();
    FixflowServices.override(
        status: status,
        tickets: tickets,
        jobs: jobs,
        workOrders: sheets,
        writes: writes);
    sl.registerSingleton<FormTemplateService>(forms);
    sl.registerSingleton<EntityDataService>(data);
    when(() => forms.getById('form-1')).thenAnswer((_) async => form());
    when(() => data.formAnswerOf(maintenance, 'm1'))
        .thenAnswer((_) async => stored);
    when(() => jobs.read(maintenance, 'm1')).thenAnswer((_) async => job());
    when(() => jobs.placeOf(any())).thenAnswer((_) async => null);
    when(() => status.catalog(any()))
        .thenAnswer((_) async => FixflowStatusCatalog.empty);
    when(() => status.availableTransitions(any(), any()))
        .thenAnswer((_) async => const []);
    when(() => status.pendingTransitions(any()))
        .thenAnswer((_) async => const []);
    when(() => writes.canHold).thenReturn(true);
    when(() => writes.waiting(any(), any()))
        .thenAnswer((_) async => List.of(waiting));
    when(() => tickets.listWorklogs(any(), entityType: maintenance))
        .thenAnswer((_) async => const []);
    when(() => tickets.listAttachments(any(), entityType: maintenance))
        .thenAnswer((_) async => const []);
    when(() => tickets.listStatusHistory(any()))
        .thenAnswer((_) async => const []);
    when(() => sheets.load(any(), entityType: maintenance))
        .thenAnswer((_) async => null);
    when(() => sheets.canManage()).thenAnswer((_) async => false);
  });

  tearDown(() async {
    FixflowServices.reset();
    AppClock.setZone(null);
    await sl.reset();
  });

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light, // its buttons are as wide as they can be
        home: const FixflowJobScreen(entityType: maintenance, id: 'm1')));
    await tester.pumpAndSettle();
  }

  final fillButton = find.byKey(const Key('fixflow_fill_checklist'));

  Future<void> open(WidgetTester tester) async {
    await show(tester);
    await tester.ensureVisible(fillButton);
    await tester.tap(fillButton);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester, {String? belt}) async {
    if (belt != null) {
      await tester.enterText(find.byType(TextFormField).evaluate().isEmpty
          ? find.byType(TextField).first
          : find.byType(TextFormField).first, belt);
    }
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  }

  testWidgets('is filled in once; afterwards the job shows the answer',
      (tester) async {
    await open(tester);
    expect(find.text('[AI-TEST] yearly check'), findsOneWidget);
    await save(tester);
    verifyNever(anyFill); // the belt is required

    when(anyFill).thenAnswer((_) async {
      stored = (
        templateId: 'form-1',
        requestId: 'r',
        at: DateTime.utc(2026, 12, 25, 22),
        values: const {'belt': '[AI-TEST] worn'},
      );
      return false;
    });
    await save(tester, belt: '[AI-TEST] worn');
    verify(() => writes.fillForm(
          entityType: maintenance,
          id: 'm1',
          templateId: 'form-1',
          values: any(
              named: 'values',
              that: containsPair('belt', '[AI-TEST] worn')),
          typed: 'State of the belt: [AI-TEST] worn',
          code: 'MNT-7',
        )).called(1);
    expect(find.text('Checklist saved'), findsOneWidget);
    expect(fillButton, findsNothing);
    expect(find.text('26.12.2026 01:00'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('fixflow_checklist_answer')));
    await tester.tap(find.byKey(const Key('fixflow_checklist_answer')));
    await tester.pumpAndSettle();
    expect(find.textContaining('[AI-TEST] worn'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    expect(find.byType(EditableText), findsNothing, reason: 'to read');
  });

  testWidgets('a job without a form has no checklist', (tester) async {
    when(() => jobs.read(maintenance, 'm1'))
        .thenAnswer((_) async => job(formId: null));
    await show(tester);
    expect(find.text('Checklist'), findsNothing);
  });

  testWidgets('the form is read with the job, for a place without a connection',
      (tester) async {
    await show(tester);
    verify(() => forms.getById('form-1')).called(1);
  });

  testWidgets('kept on the phone: shown as waiting, not offered again',
      (tester) async {
    await open(tester);
    when(anyFill).thenAnswer((_) async {
      waiting = [
        PendingOperation(
          id: 'op',
          type: PendingOperationType.create,
          entityType: kFixflowFormOpType,
          entityId: 'm1',
          data: const {},
          typed: 'State of the belt: ok',
          createdAt: DateTime.utc(2026, 12, 25, 7),
        ),
      ];
      return true;
    });
    await save(tester, belt: 'ok');
    expect(find.byKey(const ValueKey('fixflow_waiting_op')), findsOneWidget);
    expect(fillButton, findsNothing);
  });

  testWidgets('refused values: the reason stands at the field, nothing is lost',
      (tester) async {
    await open(tester);
    when(anyFill).thenThrow(const FormSubmitRefused({
      'belt': ['Say more'],
    }));
    await save(tester, belt: '[AI-TEST] typed');
    expect(find.text('Say more'), findsOneWidget);
    expect(find.text('[AI-TEST] typed'), findsOneWidget);
  });

  testWidgets('somebody was faster: told, with the answers to copy',
      (tester) async {
    await open(tester);
    when(anyFill).thenThrow(const OfflineWriteRejected(
      OperationRejection.conflict,
      messageKey: 'fixflow.mobile.checklist_taken',
      fallback: 'Somebody else has filled in the checklist of {{code}} meanwhile.',
      params: {'code': 'MNT-7'},
    ));
    await save(tester, belt: '[AI-TEST] typed');
    expect(
        find.textContaining(
            'Somebody else has filled in the checklist of MNT-7'),
        findsOneWidget);
    expect(find.text('State of the belt: [AI-TEST] typed'), findsOneWidget);
    expect(find.byKey(const Key('refused_now_copy')), findsOneWidget);
  });

  testWidgets('a picture that is only on this phone is not sent as stored',
      (tester) async {
    await open(tester);
    final field = tester.widget<DynamicFormWidget>(find.byType(DynamicFormWidget));
    field.onSubmit!(const {
      'belt': 'ok',
      'photo': {'path': '/var/mobile/tmp/x.jpg', 'name': 'x.jpg'},
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Not uploaded yet: Picture.'), findsOneWidget);
    verifyNever(anyFill);

    when(anyFill).thenAnswer((_) async => false);
    field.onSubmit!(const {
      'belt': 'ok',
      'photo': {'path': 't1/forms/x.jpg', 'name': 'x.jpg'},
    });
    await tester.pumpAndSettle();
    verify(anyFill).called(1);
  });

  testWidgets('leaving with something typed asks first', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(EditableText).first, 'x');
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(FixflowChecklistScreen), findsOneWidget);
  });

  testWidgets('a form that is gone is said', (tester) async {
    when(() => forms.getById('form-1')).thenAnswer((_) async => null);
    await open(tester);
    expect(find.textContaining('The form of this checklist is not there'),
        findsOneWidget);
  });
}
