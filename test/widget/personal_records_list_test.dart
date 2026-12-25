import 'package:flutter/material.dart' hide FormField;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../helpers/widget_test_helpers.dart';

class _MockConfigs extends Mock implements EntityConfigService {}

class _MockData extends Mock implements EntityDataService {}

class _MockTenant extends Mock implements TenantService {}

class _MockRight extends Mock implements ProjectCreateRightService {}

/// Types about a person (`read_scope = 'person_chain'`, 20261225280001): the
/// server leaves out the records of colleagues without an error, so an empty
/// list must not say that there are none.
void main() {
  late bool mayCreate;
  late Map<String, Object?> type;

  setUp(() {
    mayCreate = true;
    type = {'read_scope': 'person_chain'};
    final loc = buildFakeLocalization(locale: AppLocale.english);
    when(() => loc.localeStream)
        .thenAnswer((_) => const Stream<AppLocale>.empty());
    when(() => loc.translate('empty.no_items_named',
        params: any(named: 'params'))).thenReturn('No expense yet');
    when(() => loc.translate('empty.create_first_named',
        params: any(named: 'params'))).thenReturn('Create the first one');
    when(() => loc.translate('empty.create_named',
        params: any(named: 'params'))).thenReturn('Create now');
    registerFake<LocalizationService>(loc);

    final configs = _MockConfigs();
    when(() => configs.getByCode(any())).thenAnswer((call) async =>
        // written to the cache and read again
        EntityTypeConfig.fromJson(EntityTypeConfig.fromJson({
          'id': 'c1',
          'code': call.positionalArguments.first,
          'name': 'Expense',
          ...type,
        }).toJson()));
    registerFake<EntityConfigService>(configs);

    final tenants = _MockTenant();
    when(() => tenants.currentTenantId).thenReturn('t1');
    registerFake<TenantService>(tenants);

    final data = _MockData();
    when(() => data.setTenant(any())).thenReturn(null);
    when(() => data.statusLabels(any()))
        .thenAnswer((_) async => const <String, EntityStatusLabel>{});
    when(() => data.listEntities(any(), search: any(named: 'search')))
        .thenAnswer((_) async => const []);
    registerFake<EntityDataService>(data);

    final right = _MockRight();
    when(() => right.mayCreate(any())).thenAnswer((_) async => mayCreate);
    registerFake<ProjectCreateRightService>(right);
  });

  setUpAll(() => registerFallbackValue(
      EntityTypeConfig.fromJson(const {'id': 'x', 'code': 'x'})));
  tearDown(() => sl.reset());

  Future<void> show(WidgetTester tester, {String code = 'hr_expense'}) async {
    tester.view.physicalSize = const Size(700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester
        .pumpWidget(MaterialApp(home: EntityListScreen(typeCode: code)));
    await tester.pumpAndSettle();
  }

  final none = find.text('No expense yet');
  final notYours = find.text('No records you can see');

  testWidgets('records about a person: no claim that there are none',
      (tester) async {
    await show(tester);
    expect(notYours, findsOneWidget);
    expect(find.textContaining('about a person'), findsOneWidget);
    expect(none, findsNothing);
    expect(find.text('Create the first one'), findsNothing);
    expect(find.text('Create now'), findsOneWidget);
  });

  testWidgets('without the right to create: the same words, no button',
      (tester) async {
    mayCreate = false; // asked for projects only
    await show(tester, code: 'project');
    expect(notYours, findsOneWidget);
    expect(find.text('Create now'), findsNothing);
  });

  testWidgets('any other type, and a server without the column: as before',
      (tester) async {
    for (final row in [
      {'read_scope': 'organization'},
      <String, Object?>{},
    ]) {
      type = row;
      await show(tester);
      expect(none, findsOneWidget, reason: '$row');
      expect(notYours, findsNothing, reason: '$row');
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('built-in tr / en / de texts exist', () {
    for (final locale in [
      AppLocale.turkish,
      AppLocale.english,
      AppLocale.german,
    ]) {
      final texts = AppLocalizations.getTranslations(locale);
      expect(texts['entity.personal.empty_title'], isNotEmpty);
      expect(texts['entity.personal.empty_message'], isNotEmpty);
    }
  });
}
