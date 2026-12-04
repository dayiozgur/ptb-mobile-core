import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_pem/config/pem_screens.dart';
import 'package:protoolbag_pem/config/push_routing.dart';

/// Pem push route table: every table entry must open a real screen of this
/// app (or a core screen), and unknown types fall back to the notification list.
void main() {
  const id = '00000000-0000-4000-8000-000000000001';

  setUpAll(() {
    ScreenResolver.reset();
    ScreenResolver.addResolver(pemResolve);
  });

  String route(Map<String, dynamic> d) => pemNotificationRoute(d);

  test('mapped payloads open the Pem routes', () {
    expect(route({'entity_type':'alarm','entity_id':id}), '/admin/energy/alarms');
    expect(route({'type':'anomaly'}), '/admin/energy/anomalies');
    expect(route({'type':'bill'}), '/admin/energy/bills');
  });

  test('every table route resolves to a screen the app can open', () {
    final routes = <String>{
      ...kPemPushRoutes.listRoutes.values,
      for (final b in kPemPushRoutes.entityRoutes.values) b(id)!,
    };
    for (final r in routes) {
      expect(PushRouting.defaultCanOpen(r), isTrue, reason: r);
    }
  });

  test('unknown type / empty payload open the notification list', () {
    expect(route({'type': 'no_such_type'}), '/notifications');
    expect(route({'entity_type': 'no_such', 'entity_id': id}), '/notifications');
    expect(route({}), '/notifications');
    expect(pemNotificationRoute(null), '/notifications');
  });

  test('foreign-host link is ignored', () {
    expect(route({'action_url': 'https://evil.example.com/x'}),
        '/notifications');
  });
}
