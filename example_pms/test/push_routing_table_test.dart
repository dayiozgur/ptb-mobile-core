import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_pms/config/pms_screens.dart';
import 'package:protoolbag_pms/config/push_routing.dart';

/// Pms push route table: every table entry must open a real screen of this
/// app (or a core screen), and unknown types fall back to the notification list.
void main() {
  const id = '00000000-0000-4000-8000-000000000001';

  setUpAll(() {
    ScreenResolver.reset();
    ScreenResolver.addResolver(pmsResolve);
    registerFixflowScreens();
  });

  String route(Map<String, dynamic> d) => pmsNotificationRoute(d);

  test('mapped payloads open the Pms routes', () {
    expect(route({'entity_type':'ticket','entity_id':id}), '/fixflow/tickets/$id');
    expect(route({'entity_type':'alarm','entity_id':id}), '/alarms');
    expect(route({'type':'controller'}), '/controllers');
  });

  test('every table route resolves to a screen the app can open', () {
    final routes = <String>{
      ...kPmsPushRoutes.listRoutes.values,
      for (final b in kPmsPushRoutes.entityRoutes.values) b(id)!,
    };
    for (final r in routes) {
      expect(PushRouting.defaultCanOpen(r), isTrue, reason: r);
    }
  });

  test('unknown type / empty payload open the notification list', () {
    expect(route({'type': 'no_such_type'}), '/notifications');
    expect(route({'entity_type': 'no_such', 'entity_id': id}), '/notifications');
    expect(route({}), '/notifications');
    expect(pmsNotificationRoute(null), '/notifications');
  });

  test('foreign-host link is ignored', () {
    expect(route({'action_url': 'https://evil.example.com/x'}),
        '/notifications');
  });
}
