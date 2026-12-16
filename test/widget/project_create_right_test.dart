import 'package:flutter/material.dart' hide FormField;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../helpers/widget_test_helpers.dart';

class _MockConfigs extends Mock implements EntityConfigService {}

class _MockData extends Mock implements EntityDataService {}

class _MockTemplates extends Mock implements FormTemplateService {}

class _MockTenant extends Mock implements TenantService {}

class _MockRight extends Mock implements ProjectCreateRightService {}

/// Creating a record of type `project` needs ppm.project.manage; every other
/// type is untouched.
void main() {
  const tenant = '00000000-0000-4000-8000-000000000001';

  EntityTypeConfig cfg(String code) => EntityTypeConfig.fromJson({
        'id': '00000000-0000-4000-8000-000000000006',
        'code': code,
        'name': code,
        'is_standalone': true,
      });

  final tpl = FormTemplate.fromJson({
    'id': 't',
    'code': 'f',
    'name': 'F',
    'form_sections': [
      {
        'id': 's',
        'code': 'main',
        'title': 'Main',
        'sort_order': 1,
        'form_fields': [
          {
            'id': 'f1',
            'code': 'title',
            'label': 'Title field',
            'field_type': 'text',
            'sort_order': 1,
          },
        ],
      },
    ],
  });

  late _MockRight right;
  late _MockData data;
  late _MockConfigs configs;

  setUp(() {
    final loc = buildFakeLocalization(locale: AppLocale.english);
    when(() => loc.localeStream)
        .thenAnswer((_) => const Stream<AppLocale>.empty());
    when(() => loc.translate('common.no_access.title')).thenReturn('No access');
    when(
      () => loc.translate('empty.no_items_named', params: any(named: 'params')),
    ).thenReturn('Nothing here');
    when(
      () => loc.translate(
        'empty.create_first_named',
        params: any(named: 'params'),
      ),
    ).thenReturn('Create the first one');
    when(
      () => loc.translate('empty.create_named', params: any(named: 'params')),
    ).thenReturn('Create now');
    registerFake<LocalizationService>(loc);

    configs = _MockConfigs();
    when(() => configs.getByCode('project'))
        .thenAnswer((_) async => cfg('project'));
    when(() => configs.getByCode('ticket'))
        .thenAnswer((_) async => cfg('ticket'));
    registerFake<EntityConfigService>(configs);

    final tenants = _MockTenant();
    when(() => tenants.currentTenantId).thenReturn(tenant);
    registerFake<TenantService>(tenants);

    final templates = _MockTemplates();
    when(() => templates.getById(any())).thenAnswer((_) async => null);
    when(() => templates.getByEntityType(any())).thenAnswer((_) async => tpl);
    registerFake<FormTemplateService>(templates);

    data = _MockData();
    when(() => data.setTenant(any())).thenReturn(null);
    when(() => data.statusLabels(any()))
        .thenAnswer((_) async => const <String, EntityStatusLabel>{});
    when(() => data.listEntities(any(), search: any(named: 'search')))
        .thenAnswer((_) async => const []);
    registerFake<EntityDataService>(data);

    right = _MockRight();
    when(() => right.mayCreate(any())).thenAnswer(
      (inv) async => !ProjectCreateRightService.guards(
        inv.positionalArguments.first as String?,
      ),
    );
    registerFake<ProjectCreateRightService>(right);
  });

  setUpAll(() => registerFallbackValue(cfg('x')));
  tearDown(() => sl.reset());

  Future<void> pump(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.pumpAndSettle();
  }

  final fab = find.byType(FloatingActionButton);
  final noAccess = find.text('No access');
  final retry = find.byType(AppErrorView);

  group('EntityListScreen, project', () {
    testWidgets('with the right: button and empty-state action', (t) async {
      when(() => right.mayCreate('project')).thenAnswer((_) async => true);
      await pump(t, const EntityListScreen(typeCode: 'project'));
      expect(fab, findsOneWidget);
      expect(find.text('Create now'), findsOneWidget);
    });

    testWidgets('without the right: no button, empty state without action', (
      t,
    ) async {
      when(() => right.mayCreate('project')).thenAnswer((_) async => false);
      await pump(t, const EntityListScreen(typeCode: 'project'));
      expect(fab, findsNothing);
      expect(find.text('Create now'), findsNothing);
      expect(find.text('Create the first one'), findsNothing);
      expect(find.text('Nothing here'), findsOneWidget);
    });

    testWidgets('failed question: closed, like without the right', (t) async {
      when(() => right.mayCreate('project')).thenAnswer((_) async => false);
      await pump(t, const EntityListScreen(typeCode: 'project'));
      expect(fab, findsNothing);
    });

    testWidgets('arge_proje without the right: no button', (t) async {
      when(() => configs.getByCode('arge_proje'))
          .thenAnswer((_) async => cfg('arge_proje'));
      when(() => right.mayCreate('arge_proje')).thenAnswer((_) async => false);
      await pump(t, const EntityListScreen(typeCode: 'arge_proje'));
      expect(fab, findsNothing);
      expect(find.text('Create now'), findsNothing);
    });

    testWidgets('service missing: closed', (t) async {
      sl.unregister<ProjectCreateRightService>();
      await pump(t, const EntityListScreen(typeCode: 'project'));
      expect(fab, findsNothing);
    });
  });

  group('EntityListScreen, another type', () {
    testWidgets('unchanged: button and action, no question asked', (t) async {
      await pump(t, const EntityListScreen(typeCode: 'ticket'));
      expect(fab, findsOneWidget);
      expect(find.text('Create now'), findsOneWidget);
      verifyNever(() => right.mayCreate(any()));
    });
  });

  group('create screen opened directly', () {
    testWidgets('project without the right: no-permission state, no form', (
      t,
    ) async {
      when(() => right.mayCreate('project')).thenAnswer((_) async => false);
      await pump(t, const EntityFormScreen(typeCode: 'project'));
      expect(noAccess, findsOneWidget);
      expect(find.text('Title field', findRichText: true), findsNothing);
    });

    testWidgets('arge_proje without the right: no-permission state', (t) async {
      when(() => configs.getByCode('arge_proje'))
          .thenAnswer((_) async => cfg('arge_proje'));
      when(() => right.mayCreate('arge_proje')).thenAnswer((_) async => false);
      await pump(t, const EntityFormScreen(typeCode: 'arge_proje'));
      expect(noAccess, findsOneWidget);
      expect(find.text('Title field', findRichText: true), findsNothing);
    });

    testWidgets('failed question: error with retry, not "no permission"',
        (t) async {
      var calls = 0;
      when(() => right.mayCreate('project')).thenAnswer((_) async {
        calls++;
        return calls == 1 ? null : true;
      });
      await pump(t, const EntityFormScreen(typeCode: 'project'));
      expect(noAccess, findsNothing);
      expect(retry, findsOneWidget);
      expect(find.text('Title field', findRichText: true), findsNothing);
      // retry asks again and, answered, opens the form
      (t.widget(retry) as AppErrorView).onRetry!();
      await t.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('Title field', findRichText: true), findsOneWidget);
    });

    testWidgets('project with the right: the form', (t) async {
      when(() => right.mayCreate('project')).thenAnswer((_) async => true);
      await pump(t, const EntityFormScreen(typeCode: 'project'));
      expect(noAccess, findsNothing);
      expect(find.text('Title field', findRichText: true), findsOneWidget);
    });

    testWidgets('another type: the form, no question', (t) async {
      await pump(t, const EntityFormScreen(typeCode: 'ticket'));
      expect(find.text('Title field', findRichText: true), findsOneWidget);
      verifyNever(() => right.mayCreate(any()));
    });

    testWidgets('project wizard without the right: no-permission state', (
      t,
    ) async {
      when(() => right.mayCreate('project')).thenAnswer((_) async => false);
      await pump(t, const ProjectWizardScreen());
      expect(noAccess, findsOneWidget);
    });
  });

  group('work items need a project, as on the web', () {
    const required = 'Select a project first.';

    Future<void> save(WidgetTester t, String type, {String? id}) async {
      when(() => configs.getByCode(type)).thenAnswer((_) async => cfg(type));
      when(
        () => data.submitEntity(
          templateId: any(named: 'templateId'),
          values: any(named: 'values'),
          entityType: any(named: 'entityType'),
          entityId: any(named: 'entityId'),
          submissionId: any(named: 'submissionId'),
          asDraft: any(named: 'asDraft'),
          clientRequestId: any(named: 'clientRequestId'),
        ),
      ).thenThrow(const FormSubmitRefused({}));
      when(() => data.getEntity(any(), any())).thenAnswer((_) async => null);
      await pump(t, EntityFormScreen(typeCode: type, id: id));
      await t.tap(find.byType(AppButton).last);
      await t.pump();
    }

    int sent() => verify(
          () => data.submitEntity(
            templateId: any(named: 'templateId'),
            values: any(named: 'values'),
            entityType: any(named: 'entityType'),
            entityId: any(named: 'entityId'),
            submissionId: any(named: 'submissionId'),
            asDraft: any(named: 'asDraft'),
            clientRequestId: any(named: 'clientRequestId'),
          ),
        ).callCount;

    for (final type in ['epic', 'story', 'task', 'bug']) {
      testWidgets('$type: said on the form, the save is refused', (t) async {
        await save(t, type);
        // the note on the form and the answer to "save"
        expect(find.text(required), findsNWidgets(2));
        verifyNever(
          () => data.submitEntity(
            templateId: any(named: 'templateId'),
            values: any(named: 'values'),
            entityType: any(named: 'entityType'),
            entityId: any(named: 'entityId'),
            submissionId: any(named: 'submissionId'),
            asDraft: any(named: 'asDraft'),
            clientRequestId: any(named: 'clientRequestId'),
          ),
        );
        await t.pumpAndSettle(const Duration(seconds: 5));
      });
    }

    testWidgets('another type is sent', (t) async {
      await save(t, 'ticket');
      expect(find.text(required), findsNothing);
      expect(sent(), 1);
      await t.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('editing a task is sent', (t) async {
      await save(t, 'task', id: 'rec-1');
      expect(find.text(required), findsNothing);
      expect(sent(), 1);
      await t.pumpAndSettle(const Duration(seconds: 5));
    });
  });
}
