import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_crm/config/crm_screens.dart';
import 'package:protoolbag_crm/config/push_routing.dart';

/// Crm push route table: every table entry must open a real screen of this
/// app (or a core screen), and unknown types fall back to the notification list.

class _FakeLoc implements LocalizationService {
  @override
  String translate(String key, {Map<String, dynamic>? params}) => key;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  const id = '00000000-0000-4000-8000-000000000001';

  setUpAll(() {
    if (!sl.isRegistered<LocalizationService>()) {
      sl.registerSingleton<LocalizationService>(_FakeLoc());
    }
    ScreenResolver.reset();
    ScreenResolver.addResolver(crmResolve);
  });

  String route(Map<String, dynamic> d) => crmNotificationRoute(d);

  test('mapped payloads open the Crm routes', () {
    expect(route({'entity_type':'company','entity_id':id}), '/crm/companies/$id');
    expect(route({'entity_type':'deal','entity_id':id}), '/crm/pipeline');
    expect(route({'type':'lead'}), '/crm/leads');
    expect(route({'action_url':'/crm/companies/$id'}), '/crm/companies/$id');
  });

  test('every table route resolves to a screen the app can open', () {
    final routes = <String>{
      ...kCrmPushRoutes.listRoutes.values,
      for (final b in kCrmPushRoutes.entityRoutes.values) b(id)!,
    };
    for (final r in routes) {
      expect(PushRouting.defaultCanOpen(r), isTrue, reason: r);
    }
  });

  test('unknown type / empty payload open the notification list', () {
    expect(route({'type': 'no_such_type'}), '/notifications');
    expect(route({'entity_type': 'no_such', 'entity_id': id}), '/notifications');
    expect(route({}), '/notifications');
    expect(crmNotificationRoute(null), '/notifications');
  });

  test('foreign-host link is ignored', () {
    expect(route({'action_url': 'https://evil.example.com/x'}),
        '/notifications');
  });
}
