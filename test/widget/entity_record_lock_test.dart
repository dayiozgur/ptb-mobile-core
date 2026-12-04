import 'dart:async';

import 'package:flutter/material.dart' hide FormField;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../helpers/widget_test_helpers.dart';

class _MockConfigs extends Mock implements EntityConfigService {}

class _MockData extends Mock implements EntityDataService {}

class _MockTemplates extends Mock implements FormTemplateService {}

class _MockTenant extends Mock implements TenantService {}

class _MockAccess extends Mock implements FieldAccessService {}

/// MB-03: record lock by status and field rules on the generic record pages
/// (EntityDetailScreen / EntityFormScreen).
void main() {
  const tenant = '00000000-0000-4000-8000-000000000001';
  const recordId = '00000000-0000-4000-8000-000000000005';

  final config = EntityTypeConfig.fromJson(const {
    'id': '00000000-0000-4000-8000-000000000006',
    'code': 'ticket',
    'name': 'Ticket',
    'is_standalone': true,
  });

  final tpl = FormTemplate.fromJson({
    'id': 't',
    'code': 'ticket_form',
    'name': 'Ticket',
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
            'label': 'Title',
            'field_type': 'text',
            'sort_order': 1,
          },
          {
            'id': 'f2',
            'code': 'cost',
            'label': 'Internal cost',
            'field_type': 'text',
            'sort_order': 2,
          },
          {
            'id': 'f3',
            'code': 'customer',
            'label': 'Customer',
            'field_type': 'text',
            'sort_order': 3,
          },
        ],
      },
    ],
  });

  const entity = GenericEntity(
    id: recordId,
    entityType: 'ticket',
    subject: 'Leak',
    status: 'closed',
    fieldValues: {'title': 'Leak', 'cost': '120', 'customer': 'ACME'},
  );

  final rules = FieldAccessRules.parse({
    'ticket': {'cost': 'hidden', 'customer': 'readonly'},
  }, 'ticket');

  late _MockData data;
  late _MockAccess access;

  setUpAll(() {
    registerFallbackValue(config);
    registerFallbackValue(<String, dynamic>{});
  });

  setUp(() {
    final loc = buildFakeLocalization(locale: AppLocale.english);
    when(() => loc.localeStream)
        .thenAnswer((_) => const Stream<AppLocale>.empty());
    registerFake<LocalizationService>(loc);

    final configs = _MockConfigs();
    when(() => configs.getByCode('ticket')).thenAnswer((_) async => config);
    registerFake<EntityConfigService>(configs);

    final tenantService = _MockTenant();
    when(() => tenantService.currentTenantId).thenReturn(tenant);
    registerFake<TenantService>(tenantService);

    final templates = _MockTemplates();
    when(() => templates.getById(any())).thenAnswer((_) async => null);
    when(() => templates.getByEntityType(any())).thenAnswer((_) async => tpl);
    registerFake<FormTemplateService>(templates);

    data = _MockData();
    when(() => data.setTenant(any())).thenReturn(null);
    when(() => data.getEntity(any(), any())).thenAnswer((_) async => entity);
    when(() => data.statusLabels(any()))
        .thenAnswer((_) async => const <String, EntityStatusLabel>{});
    registerFake<EntityDataService>(data);

    access = _MockAccess();
    when(() => access.rulesFor(any())).thenAnswer((_) async => rules);
    registerFake<FieldAccessService>(access);
  });

  tearDown(() => sl.reset());

  void lockAs(RecordLockState lock) {
    when(() => access.lockStateFor(
          entityType: any(named: 'entityType'),
          status: any(named: 'status'),
          isStandalone: any(named: 'isStandalone'),
        )).thenAnswer((_) async => lock);
  }

  Future<void> pump(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.pumpAndSettle();
  }

  Finder text(String v) => find.text(v, findRichText: true);
  final editAction = find.byKey(const ValueKey('entity-edit-action'));
  final badge = find.byKey(const ValueKey('record-locked-badge'));

  group('EntityDetailScreen', () {
    testWidgets('locked, may not unlock: badge + hint, no edit, hidden field '
        'not shown', (tester) async {
      lockAs(const RecordLockState(locked: true));
      await pump(tester,
          const EntityDetailScreen(typeCode: 'ticket', id: recordId));
      expect(badge, findsOneWidget);
      expect(text('Locked'), findsOneWidget);
      expect(text('This record is in a locked status; its fields cannot be '
          'changed. You can still change its status.'), findsOneWidget);
      expect(editAction, findsNothing);
      // the status change stays available
      expect(find.byIcon(Icons.swap_horiz), findsOneWidget);
      expect(text('Internal cost'), findsNothing);
      expect(text('120'), findsNothing);
      expect(text('ACME'), findsOneWidget);
    });

    testWidgets('locked, may unlock: edit offered with the unlock hint',
        (tester) async {
      lockAs(const RecordLockState(locked: true, canUnlock: true));
      await pump(tester,
          const EntityDetailScreen(typeCode: 'ticket', id: recordId));
      expect(badge, findsOneWidget);
      expect(
          text('The record is locked; you can edit it because you are '
              'allowed to unlock.'),
          findsOneWidget);
      expect(editAction, findsOneWidget);
    });

    testWidgets('not locked: no badge, edit offered', (tester) async {
      lockAs(RecordLockState.open);
      await pump(tester,
          const EntityDetailScreen(typeCode: 'ticket', id: recordId));
      expect(badge, findsNothing);
      expect(editAction, findsOneWidget);
    });

    testWidgets('lookup failure: today\'s page (no badge, edit offered)',
        (tester) async {
      when(() => access.rulesFor(any())).thenThrow(StateError('x'));
      lockAs(const RecordLockState(locked: true));
      await pump(tester,
          const EntityDetailScreen(typeCode: 'ticket', id: recordId));
      expect(badge, findsNothing);
      expect(editAction, findsOneWidget);
      expect(text('Internal cost'), findsOneWidget);
    });
  });

  group('EntityFormScreen (edit)', () {
    testWidgets('locked, may not unlock: read-only with the notice, no save',
        (tester) async {
      lockAs(const RecordLockState(locked: true));
      await pump(tester,
          const EntityFormScreen(typeCode: 'ticket', id: recordId));
      expect(find.byKey(const ValueKey('record-locked-notice')), findsOneWidget);
      expect(find.byType(AppButton), findsNothing);
      expect(find.byType(EditableText), findsNothing);
    });

    testWidgets('locked, may unlock: editable, hint shown', (tester) async {
      lockAs(const RecordLockState(locked: true, canUnlock: true));
      await pump(tester,
          const EntityFormScreen(typeCode: 'ticket', id: recordId));
      expect(
          text('The record is locked; you can edit it because you are '
              'allowed to unlock.'),
          findsOneWidget);
      expect(find.byType(AppButton), findsOneWidget);
    });

    testWidgets('save sends only editable fields', (tester) async {
      lockAs(RecordLockState.open);
      when(() => data.submitEntity(
            templateId: any(named: 'templateId'),
            values: any(named: 'values'),
            entityType: any(named: 'entityType'),
            entityId: any(named: 'entityId'),
            submissionId: any(named: 'submissionId'),
            asDraft: any(named: 'asDraft'),
          )).thenAnswer((_) async => <String, dynamic>{});
      await pump(tester,
          const EntityFormScreen(typeCode: 'ticket', id: recordId));
      expect(text('Internal cost'), findsNothing);
      await tester.tap(find.byType(AppButton));
      await tester.pumpAndSettle();
      final sent = verify(() => data.submitEntity(
            templateId: any(named: 'templateId'),
            values: captureAny(named: 'values'),
            entityType: any(named: 'entityType'),
            entityId: any(named: 'entityId'),
            submissionId: any(named: 'submissionId'),
            asDraft: any(named: 'asDraft'),
          )).captured.single;
      expect(sent, {'title': 'Leak'});
    });

    testWidgets('a lock refusal shows the calm text and re-reads the rules',
        (tester) async {
      lockAs(RecordLockState.open);
      when(() => access.invalidate()).thenReturn(null);
      when(() => data.submitEntity(
                templateId: any(named: 'templateId'),
                values: any(named: 'values'),
                entityType: any(named: 'entityType'),
                entityId: any(named: 'entityId'),
                submissionId: any(named: 'submissionId'),
                asDraft: any(named: 'asDraft'),
              ))
          .thenThrow(const PostgrestException(
              message: 'record_locked: x is in locked status closed',
              code: '42501'));
      await pump(tester,
          const EntityFormScreen(typeCode: 'ticket', id: recordId));
      lockAs(const RecordLockState(locked: true));
      await tester.tap(find.byType(AppButton));
      await tester.pumpAndSettle();
      verify(() => access.invalidate()).called(1);
      expect(text(AccessErrors.lockedFallback), findsOneWidget); // MB-02 text
      expect(find.byKey(const ValueKey('record-locked-notice')), findsOneWidget);
      expect(find.byType(AppButton), findsNothing);
    });
  });
}
