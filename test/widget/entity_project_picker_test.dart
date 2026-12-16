import 'package:flutter/material.dart' hide FormField;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../helpers/widget_test_helpers.dart';

class _MockConfigs extends Mock implements EntityConfigService {}

class _MockData extends Mock implements EntityDataService {}

class _MockTemplates extends Mock implements FormTemplateService {}

class _MockTenant extends Mock implements TenantService {}

class _MockPerms extends Mock implements PpmPermissionService {}

/// Epic, story, task and bug are created in a project: the person chooses it
/// (or it comes from the project screen), the project's rights are asked, and
/// the project travels with the save.
void main() {
  const tenant = '00000000-0000-4000-8000-000000000001';
  const alpha = '00000000-0000-4000-8000-0000000000a1';
  const beta = '00000000-0000-4000-8000-0000000000b2';

  EntityTypeConfig cfg(String code) => EntityTypeConfig.fromJson({
        'id': '00000000-0000-4000-8000-000000000006',
        'code': code,
        'name': code,
        'is_standalone': true,
      });

  GenericEntity project(String id, String subject) =>
      GenericEntity(id: id, subject: subject, entityType: 'project');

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

  late _MockData data;
  late _MockPerms perms;
  late List<String?> searches;
  late bool listFails;

  setUpAll(() {
    registerFallbackValue(cfg('x'));
  });

  setUp(() {
    final loc = buildFakeLocalization(locale: AppLocale.english);
    when(() => loc.localeStream)
        .thenAnswer((_) => const Stream<AppLocale>.empty());
    when(() => loc.translate(any(), params: any(named: 'params')))
        .thenAnswer((inv) => inv.positionalArguments.first as String);
    registerFake<LocalizationService>(loc);

    final configs = _MockConfigs();
    when(() => configs.getByCode(any())).thenAnswer(
        (inv) async => cfg(inv.positionalArguments.first as String));
    registerFake<EntityConfigService>(configs);

    final tenants = _MockTenant();
    when(() => tenants.currentTenantId).thenReturn(tenant);
    registerFake<TenantService>(tenants);

    final templates = _MockTemplates();
    when(() => templates.getById(any())).thenAnswer((_) async => null);
    when(() => templates.getByEntityType(any())).thenAnswer((_) async => tpl);
    registerFake<FormTemplateService>(templates);

    searches = [];
    listFails = false;
    data = _MockData();
    when(() => data.setTenant(any())).thenReturn(null);
    when(() => data.getEntity(any(), any())).thenAnswer((inv) async {
      final id = inv.positionalArguments[1] as String;
      return id == alpha ? project(alpha, 'Alpha') : null;
    });
    when(() => data.listEntities(any(),
        limit: any(named: 'limit'),
        offset: any(named: 'offset'),
        search: any(named: 'search'))).thenAnswer((inv) async {
      if (listFails) throw Exception('connection lost');
      final config = inv.positionalArguments.first as EntityTypeConfig;
      if (config.code != 'project') return const [];
      final search = inv.namedArguments[#search] as String?;
      searches.add(search);
      final all = [project(alpha, 'Alpha'), project(beta, 'Beta')];
      return [
        for (final p in all)
          if (search == null ||
              search.isEmpty ||
              p.subject!.toLowerCase().contains(search.toLowerCase()))
            p,
      ];
    });
    when(() => data.submitEntity(
          templateId: any(named: 'templateId'),
          values: any(named: 'values'),
          entityType: any(named: 'entityType'),
          entityId: any(named: 'entityId'),
          submissionId: any(named: 'submissionId'),
          asDraft: any(named: 'asDraft'),
          clientRequestId: any(named: 'clientRequestId'),
          parentEntityId: any(named: 'parentEntityId'),
        )).thenAnswer((_) async => <String, dynamic>{});
    registerFake<EntityDataService>(data);

    perms = _MockPerms();
    when(() => perms.load(any())).thenAnswer((_) async => PpmPermissions.open);
  });

  tearDown(() => sl.reset());

  Future<void> pump(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.pumpAndSettle();
  }

  const required = 'Select a project first.';
  final field = find.byKey(const ValueKey('entity-project-field'));

  Future<void> tapSave(WidgetTester t) async {
    await t.tap(find.byType(AppButton).last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
  }

  VerificationResult sent({String? parent}) => verify(() => data.submitEntity(
        templateId: any(named: 'templateId'),
        values: any(named: 'values'),
        entityType: any(named: 'entityType'),
        entityId: any(named: 'entityId'),
        submissionId: any(named: 'submissionId'),
        asDraft: any(named: 'asDraft'),
        clientRequestId: any(named: 'clientRequestId'),
        parentEntityId: parent ?? any(named: 'parentEntityId'),
      ));

  group('choosing the project', () {
    testWidgets('lists the visible projects; the choice is sent as the parent',
        (t) async {
      await pump(t, EntityFormScreen(typeCode: 'task', permissions: perms));
      expect(find.text('Select a project'), findsOneWidget);
      await t.tap(field);
      await t.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('project-$beta')));
      await t.pumpAndSettle();
      expect(find.text('Beta'), findsOneWidget);
      expect(find.text(required), findsNothing);

      await tapSave(t);
      sent(parent: beta).called(1);
      await t.pumpAndSettle(const Duration(seconds: 5));
    });

    test('"more" skips no project when both project types have rows', () async {
      when(() => data.listEntities(any(),
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
          search: any(named: 'search'))).thenAnswer((inv) async {
        final code = (inv.positionalArguments.first as EntityTypeConfig).code;
        final count = code == 'project' ? 45 : 5;
        final limit = inv.namedArguments[#limit] as int;
        final offset = inv.namedArguments[#offset] as int;
        return [
          for (var i = offset; i < count && i < offset + limit; i++)
            project('$code-$i', '$code $i'),
        ];
      });
      final seen = <String>[];
      var offset = 0;
      var more = true;
      while (more) {
        final page = await loadProjectPage(offset: offset, limit: 20);
        seen.addAll(page.projects.map((p) => p.id));
        more = page.hasMore;
        offset += 20;
      }
      expect(seen, hasLength(50));
      expect(seen.toSet(), hasLength(50));
    });

    testWidgets('"More" in the sheet asks for the next page of each type',
        (t) async {
      final offsets = <int>[];
      when(() => data.listEntities(any(),
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
          search: any(named: 'search'))).thenAnswer((inv) async {
        final code = (inv.positionalArguments.first as EntityTypeConfig).code;
        final count = code == 'project' ? 25 : 5;
        final limit = inv.namedArguments[#limit] as int;
        final offset = inv.namedArguments[#offset] as int;
        if (code == 'project') offsets.add(offset);
        return [
          for (var i = offset; i < count && i < offset + limit; i++)
            project('$code-$i', '$code $i'),
        ];
      });
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showProjectPicker(context),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('More'), 300,
          scrollable: find.byType(Scrollable).last);
      final button = find.ancestor(
          of: find.text('More'), matching: find.byType(AppButton));
      t.widget<AppButton>(button).onPressed!();
      await t.pumpAndSettle();
      expect(offsets, [0, 20]);
    });

    testWidgets('search narrows the list', (t) async {
      await pump(t, EntityFormScreen(typeCode: 'epic', permissions: perms));
      await t.tap(field);
      await t.pumpAndSettle();
      await t.enterText(find.byType(EditableText).last, 'alp');
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(searches.last, 'alp');
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsNothing);
    });

    testWidgets('a failed read is an error with a retry, not "no projects"',
        (t) async {
      listFails = true;
      await pump(t, EntityFormScreen(typeCode: 'bug', permissions: perms));
      await t.tap(field);
      await t.pumpAndSettle();
      expect(find.byType(AppErrorView), findsOneWidget);
      expect(find.text('No projects yet'), findsNothing);
      listFails = false;
      (t.widget(find.byType(AppErrorView)) as AppErrorView).onRetry!();
      await t.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
    });

    testWidgets('no project chosen: the save is refused', (t) async {
      await pump(t, EntityFormScreen(typeCode: 'story', permissions: perms));
      await tapSave(t);
      expect(find.text(required), findsNWidgets(2));
      verifyNever(() => data.submitEntity(
            templateId: any(named: 'templateId'),
            values: any(named: 'values'),
            entityType: any(named: 'entityType'),
            entityId: any(named: 'entityId'),
            submissionId: any(named: 'submissionId'),
            asDraft: any(named: 'asDraft'),
            clientRequestId: any(named: 'clientRequestId'),
            parentEntityId: any(named: 'parentEntityId'),
          ));
      await t.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('opened from a project: already chosen, named, sent',
        (t) async {
      await pump(
          t,
          EntityFormScreen(
              typeCode: 'task', parentEntityId: alpha, permissions: perms));
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text(required), findsNothing);
      await tapSave(t);
      sent(parent: alpha).called(1);
      await t.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('a type without a project has no picker', (t) async {
      await pump(t, EntityFormScreen(typeCode: 'lead', permissions: perms));
      expect(field, findsNothing);
    });
  });

  group("the project's own rights", () {
    testWidgets('issue.create missing: calm refusal, nothing sent', (t) async {
      when(() => perms.load(alpha)).thenAnswer((_) async =>
          const PpmPermissions(enforced: true, actions: {'issue.edit'}));
      await pump(
          t,
          EntityFormScreen(
              typeCode: 'task', parentEntityId: alpha, permissions: perms));
      await tapSave(t);
      expect(find.text('You do not have permission to perform this action'),
          findsOneWidget);
      verifyNever(() => data.submitEntity(
            templateId: any(named: 'templateId'),
            values: any(named: 'values'),
            entityType: any(named: 'entityType'),
            entityId: any(named: 'entityId'),
            submissionId: any(named: 'submissionId'),
            asDraft: any(named: 'asDraft'),
            clientRequestId: any(named: 'clientRequestId'),
            parentEntityId: any(named: 'parentEntityId'),
          ));
      await t.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('issue.create granted: sent', (t) async {
      when(() => perms.load(alpha)).thenAnswer((_) async =>
          const PpmPermissions(enforced: true, actions: {'issue.create'}));
      await pump(
          t,
          EntityFormScreen(
              typeCode: 'task', parentEntityId: alpha, permissions: perms));
      await tapSave(t);
      sent(parent: alpha).called(1);
      await t.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('rights unreadable (offline): not "no permission", sent',
        (t) async {
      // PpmPermissionService.load answers "open" when the read fails.
      when(() => perms.load(alpha))
          .thenAnswer((_) async => PpmPermissions.open);
      await pump(
          t,
          EntityFormScreen(
              typeCode: 'task', parentEntityId: alpha, permissions: perms));
      await tapSave(t);
      expect(find.text('You do not have permission to perform this action'),
          findsNothing);
      sent(parent: alpha).called(1);
      await t.pumpAndSettle(const Duration(seconds: 5));
    });
  });
}
