import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_fixflow/config/fixflow_app_screens.dart';
import 'package:protoolbag_fixflow/config/push_routing.dart';

/// Fixflow push route table: every table entry must open a real screen of this
/// app (or a core screen), and unknown types fall back to the notification list.
void main() {
  const id = '00000000-0000-4000-8000-000000000001';

  setUpAll(() {
    ScreenResolver.reset();
    registerFixflowAppScreens();
  });

  String route(Map<String, dynamic> d) => fixflowNotificationRoute(d);

  test('mapped payloads open the Fixflow routes', () {
    expect(route({'entity_type':'ticket','entity_id':id}), '/fixflow/tickets/$id');
    expect(route({'action_url':'/fixflow/tickets/$id'}), '/fixflow/tickets/$id');
    expect(route({'type':'ACTION_REQUIRED'}), '/fixflow/approvals');
    expect(route({'type':'sla'}), '/fixflow/sla');
    expect(route({'entity_type': 'maintenance', 'entity_id': id}),
        '/fixflow/maintenance/$id');
  });

  test('every table route resolves to a screen the app can open', () {
    final routes = <String>{
      ...kFixflowPushRoutes.listRoutes.values,
      for (final b in kFixflowPushRoutes.entityRoutes.values) b(id)!,
    };
    for (final r in routes) {
      expect(PushRouting.defaultCanOpen(r), isTrue, reason: r);
    }
  });

  test('unknown type / empty payload open the notification list', () {
    expect(route({'type': 'no_such_type'}), '/notifications');
    expect(route({'entity_type': 'no_such', 'entity_id': id}), '/notifications');
    expect(route({}), '/notifications');
    expect(fixflowNotificationRoute(null), '/notifications');
  });

  test('foreign-host link is ignored', () {
    expect(route({'action_url': 'https://evil.example.com/x'}),
        '/notifications');
  });
}
