import 'package:flutter/material.dart' hide FormField;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../helpers/fake_form_server.dart';
import '../helpers/supabase_fakes.dart';
import '../helpers/widget_test_helpers.dart';

class _MockCache extends Mock implements CacheManager {}

class _MockConfigs extends Mock implements EntityConfigService {}

class _MockTemplates extends Mock implements FormTemplateService {}

class _MockTenant extends Mock implements TenantService {}

class _MockData extends Mock implements EntityDataService {}

class _MockPlanner extends Mock implements PlannerLinkService {}

class _MockRight extends Mock implements ProjectCreateRightService {}

/// The create screens over the two steps of a create: a save whose second step
/// failed is said so, and pressing again never makes a second record.
void main() {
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

  late FakeFormServer server;

  setUp(() {
    final loc = buildFakeLocalization(locale: AppLocale.english);
    when(() => loc.localeStream)
        .thenAnswer((_) => const Stream<AppLocale>.empty());
    when(() => loc.translate(any(), params: any(named: 'params')))
        .thenAnswer((inv) => inv.positionalArguments.first as String);
    registerFake<LocalizationService>(loc);

    final configs = _MockConfigs();
    when(() => configs.getByCode(any())).thenAnswer((inv) async {
      final code = inv.positionalArguments.first as String;
      return EntityTypeConfig(
        id: code,
        code: code,
        name: code,
        defaultFormTemplateId: 't',
        isStandalone: !const {'ticket', 'maintenance'}.contains(code),
      );
    });
    registerFake<EntityConfigService>(configs);

    final tenants = _MockTenant();
    when(() => tenants.currentTenantId).thenReturn('tenant-1');
    registerFake<TenantService>(tenants);

    final templates = _MockTemplates();
    when(() => templates.getById(any())).thenAnswer((_) async => tpl);
    registerFake<FormTemplateService>(templates);

    final right = _MockRight();
    when(() => right.mayCreate(any())).thenAnswer((_) async => true);
    registerFake<ProjectCreateRightService>(right);

    final h = SupabaseHarness();
    server = FakeFormServer(h);
    registerFake<SupabaseClient>(h.client);
    registerFake<EntityDataService>(
        EntityDataService(supabase: h.client, cacheManager: _MockCache()));
  });

  tearDown(() {
    ScreenResolver.reset();
    return sl.reset();
  });

  Future<void> pump(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp.router(
      routerConfig: GoRouter(routes: [
        GoRoute(path: '/', builder: (_, __) => screen),
        GoRoute(
          path: '/entities/:type',
          builder: (_, __) => const Text('list'),
          routes: [
            GoRoute(path: ':id', builder: (_, __) => const Text('detail')),
          ],
        ),
      ]),
    ));
    await tester.pumpAndSettle();
  }

  const refused = PostgrestException(message: 'denied', code: '42501');
  final notice = find.byKey(const ValueKey('entity-not-finished'));
  final save = find.widgetWithText(AppButton, 'Save');
  final retry = find.widgetWithText(AppButton, 'Retry');

  group('EntityFormScreen (create)', () {
    testWidgets('saved, not finished: says so, retry finishes the same record',
        (t) async {
      server.updateError = Exception('connection lost');
      await pump(t, const EntityFormScreen(typeCode: 'lead'));
      await t.enterText(find.byType(EditableText), 'Pump');
      await t.tap(save);
      await t.pumpAndSettle();

      expect(notice, findsOneWidget);
      expect(save, findsNothing, reason: 'the sent values are fixed');
      expect(find.byType(EditableText), findsNothing);
      expect(
          find.descendant(
              of: notice,
              matching: find.text('Saved. The action could not be completed. '
                  'Please try again.')),
          findsOneWidget);

      server.updateError = null;
      await t.tap(retry);
      await t.pumpAndSettle();
      expect(find.text('list'), findsOneWidget);
      expect(server.bodies, hasLength(1));
      expect(server.records.single['subject'], 'Pump');
    });

    testWidgets('refused: says so, offers no retry', (t) async {
      server.updateError = refused;
      await pump(t, const EntityFormScreen(typeCode: 'lead'));
      await t.tap(save);
      await t.pumpAndSettle();
      expect(notice, findsOneWidget);
      expect(retry, findsNothing);
    });

    testWidgets('the answer of the first step is lost: saving again makes no '
        'second record', (t) async {
      server.loseSubmitAnswer = true;
      await pump(t, const EntityFormScreen(typeCode: 'lead'));
      await t.tap(save);
      await t.pumpAndSettle();
      expect(notice, findsNothing, reason: 'nobody knows that it was saved');

      server.loseSubmitAnswer = false;
      await t.tap(save);
      await t.pumpAndSettle();
      expect(server.bodies, hasLength(2));
      expect(server.rows, hasLength(1));
      expect(server.records, hasLength(1));
    });
  });

  testWidgets('project wizard: pressing create again finishes the same project',
      (t) async {
    server.updateError = Exception('connection lost');
    final planner = _MockPlanner();
    when(() => planner.getConnection()).thenAnswer((_) async => null);
    registerFake<PlannerLinkService>(planner);
    await pump(t, const ProjectWizardScreen());
    await t.enterText(find.byType(EditableText).first, 'Plant');
    await t.pumpAndSettle();
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();
    await t.tap(find.text('Create project'));
    await t.pumpAndSettle();
    expect(find.text('Saved. The action could not be completed. '
        'Please try again.'), findsOneWidget);
    expect(server.rows, hasLength(1));

    server.updateError = null;
    await t.pump(const Duration(seconds: 5)); // the message covers the button
    await t.pumpAndSettle();
    await t.tap(find.text('Create project'));
    await t.pumpAndSettle();
    expect(server.bodies, hasLength(1));
    expect(server.rows, hasLength(1));
    expect(server.records.single['subject'], 'Plant');
    expect(find.text('detail'), findsOneWidget);
  });

  group('create entry of types with a table of their own', () {
    final fab = find.byType(FloatingActionButton);

    void withFixflowScreens() =>
        ScreenResolver.addResolver(fixflowResolve);

    setUp(() {
      registerFallbackValue(
          const EntityTypeConfig(id: 'x', code: 'x', name: 'x'));
      final data = _MockData();
      when(() => data.setTenant(any())).thenReturn(null);
      when(() => data.statusLabels(any()))
          .thenAnswer((_) async => const <String, EntityStatusLabel>{});
      when(() => data.listEntities(any(), search: any(named: 'search')))
          .thenAnswer((_) async => const []);
      registerFake<EntityDataService>(data);
    });

    for (final type in ['ticket', 'maintenance']) {
      testWidgets('$type: not offered where the app has its own screen',
          (t) async {
        withFixflowScreens();
        await pump(t, EntityListScreen(typeCode: type));
        expect(fab, findsNothing);
      });
    }

    testWidgets('work_request (opened by form-submit) and others: offered',
        (t) async {
      withFixflowScreens();
      await pump(t, const EntityListScreen(typeCode: 'work_request'));
      expect(fab, findsOneWidget);
    });
  });
}
