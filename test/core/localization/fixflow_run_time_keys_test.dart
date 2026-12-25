import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/widget_test_helpers.dart';

/// Texts of FixFlow whose key is put together at run time: no search for
/// literal keys finds them, and without a connection only the built-in ones
/// are there.
void main() {
  final keys = [
    for (final side in ['remaining', 'overdue'])
      for (final unit in ['d', 'h', 'm', 'bh', 'bm'])
        'fixflow.sla.time.${side}_$unit',
    for (final kind in ['periodic', 'preventive', 'repair', 'inspection'])
      'fixflow.maintenance_type.$kind',
    for (var day = 1; day <= 7; day++) 'fixflow.pm.weekday.$day',
    for (final unit in ['piece', 'set', 'box', 'hour', 'kg', 'm', 'l'])
      'catalog.unit.$unit',
  ];
  for (final locale in [AppLocale.turkish, AppLocale.english, AppLocale.german]) {
    test('are built in: ${locale.name}', () {
      final words = AppLocalizations.getTranslations(locale);
      expect(keys.where((k) => (words[k] ?? '').isEmpty), isEmpty);
    });
  }

  test('an amount says its unit as the web does', () {
    final loc = buildFakeLocalization(overrides: {
      'catalog.unit.piece': 'Stück',
      'fixflow.mobile.unit_minute_short': 'Min.',
    });
    registerFake<LocalizationService>(loc);
    addTearDown(sl.reset);
    expect(fixflowAmount(quantity: 2, unitCode: 'piece'), '2 Stück');
    expect(fixflowAmount(quantity: 1.5, unitCode: 'bundle'), endsWith(' bundle'));
    expect(fixflowAmount(minutes: 45), '45 Min.');
  });

  test('a kind of maintenance is named in the language of the person', () {
    registerFake<LocalizationService>(buildFakeLocalization(
        overrides: {'fixflow.maintenance_type.preventive': 'Vorbeugend'}));
    addTearDown(sl.reset);
    expect(fixflowMaintenanceType('Preventive'), 'Vorbeugend');
  });

  test('a kind of maintenance nobody has named is made readable', () {
    expect(fixflowMaintenanceType('deep_clean'), 'Deep clean');
    expect(fixflowMaintenanceType('Preventive'), 'Preventive');
    expect(fixflowMaintenanceType(' '), '');
    expect(fixflowMaintenanceType(null), '');
  });
}
