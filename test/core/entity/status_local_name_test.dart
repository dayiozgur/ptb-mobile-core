import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/supabase_fakes.dart';
import '../../helpers/widget_test_helpers.dart';
import '../fixflow/fixflow_test_utils.dart';

class _MockCache extends Mock implements CacheManager {}

/// Names of statuses and steps in the reader's language (`name_i18n`, server of
/// 20261225160001) and without the column (the server before it).
void main() {
  late SupabaseHarness h;
  var locale = AppLocale.german;

  const product = {'status.open': 'Offen (Produkt)', 'status.closed': 'Zu'};
  String tr(String key) => product[key] ?? key;

  setUp(() {
    h = SupabaseHarness();
    locale = AppLocale.german;
    final loc = buildFakeLocalization();
    when(() => loc.currentLocale).thenAnswer((_) => locale);
    registerFake<LocalizationService>(loc);
  });
  tearDown(() => sl.reset());

  EntityDataService entities() => EntityDataService(
        supabase: h.client,
        cacheManager: _MockCache(),
        translate: tr,
        rolesResolver: () async => const {'technician'},
      );
  FixflowStatusService fixflow() => FixflowStatusService(
        supabase: h.client,
        session: FixflowSession.fixed(
            userId: 'u1', tenantId: 't1', roles: {'technician'}),
        translate: tr,
      );

  Map<String, dynamic> status(String code, String name,
          {Object? i18n, bool system = false, int order = 0}) =>
      {
        'id': 'id-$code',
        'code': code,
        'name': name,
        if (i18n != null) 'name_i18n': i18n,
        'is_system': system,
        'sort_order': order,
        'metadata': null,
      };

  final definitions = [
    // the tenant wrote its own words: they win over the product's text
    status('open', 'Açık',
        system: true, i18n: {'tr': 'Yeni iş', 'de': 'Neuer Auftrag'}),
    status('closed', 'Kapalı', system: true, order: 1),
    status('waiting', 'Bekliyor', order: 2, i18n: {'en': 'Waiting'}),
    status('own', 'Parça bekliyor', order: 3),
  ];

  test('loadStatusDefinitions: own words, product text, English, stored name',
      () async {
    h.stubFrom('status_definitions', result: definitions);
    final rows = await entities().loadStatusDefinitions('ticket');
    expect(rows.map((r) => r['name']),
        ['Neuer Auftrag', 'Zu', 'Waiting', 'Parça bekliyor']);
  });

  test('FixFlow catalogue: the same names, in the language of the moment',
      () async {
    h.stubFrom('status_definitions', result: definitions);
    final svc = fixflow();
    var c = await svc.catalog('ticket');
    expect([for (final s in c.statuses) s.name],
        ['Neuer Auftrag', 'Zu', 'Waiting', 'Parça bekliyor']);

    locale = AppLocale.turkish;
    c = await svc.catalog('ticket');
    expect(c.nameOf('open'), 'Yeni iş',
        reason: 'the language was changed in the settings');
  });

  test('labels of a list: in the language of the moment too', () async {
    h.stubFrom('status_definitions', result: definitions);
    final svc = entities();
    expect((await svc.statusLabels('ticket'))['open']?.name, 'Neuer Auftrag');
    locale = AppLocale.turkish;
    expect((await svc.statusLabels('ticket'))['open']?.name, 'Yeni iş');
  });

  final steps = [
    {
      'id': 'tx1',
      'name': 'Başla',
      'name_i18n': {'tr': 'Başla', 'de': 'Beginnen'},
      'sort_order': 0,
      'from_status': {'code': 'open'},
      'to_status': status('closed', 'Kapalı', i18n: {'de': 'Erledigt'}),
    },
    {
      'id': 'tx2',
      'name': 'Beklet',
      'sort_order': 1,
      'from_status': {'code': 'open'},
      'to_status': status('own', 'Parça bekliyor'),
    },
  ];

  test('steps: name of the step and of the status it leads to', () async {
    h.stubFrom('status_transitions', result: steps);
    final own = await entities().availableTransitions('ticket', 'open');
    expect(own.map((t) => t.name), ['Beginnen', 'Beklet']);
    expect(StatusTransitionRules.localizedName(own.first.toRow, tr), 'Erledigt');

    // FixFlow asks the server which steps there are; the names of the statuses
    // come from the catalogue.
    h.stubFrom('status_definitions', result: [
      status('closed', 'Kapalı', i18n: {'de': 'Erledigt'}),
      status('own', 'Parça bekliyor', order: 1),
    ]);
    h.stubRpc('fn_status_allowed_next', result: [
      for (final s in steps)
        {
          'transition_id': s['id'],
          'name': s['name'],
          'name_i18n': s['name_i18n'],
          'from_code': 'open',
          'to_code': (s['to_status'] as Map)['code'],
        },
    ]);
    final ff = await fixflow().availableTransitions('ticket', 'open');
    expect(ff.map((t) => t.name), ['Beginnen', 'Beklet']);
    expect(ff.map((t) => t.toStatus.name), ['Erledigt', 'Parça bekliyor']);
  });

  test('no read names the new column: the server before it refuses that (42703)',
      () async {
    h.stubFrom('status_definitions', result: definitions);
    h.stubFrom('status_transitions', result: steps);
    await entities().loadStatusDefinitions('ticket');
    final asked = [callsNamed(h, 'status_definitions', 'select').single.first];
    await fixflow().catalog('ticket');
    asked.add(callsNamed(h, 'status_definitions', 'select').single.first);
    await entities().availableTransitions('ticket', 'open');
    asked.add(callsNamed(h, 'status_transitions', 'select').single.first);
    for (final columns in asked.cast<String>()) {
      expect(columns, isNot(contains('name_i18n')));
      expect(columns, contains('*'), reason: 'it comes when it is there');
    }
    for (final columns in asked.skip(2).cast<String>()) {
      expect(columns, contains('to_status:status_definitions!to_status_id(*)'));
    }
  });
}
