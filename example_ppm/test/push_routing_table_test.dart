import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_ppm/config/ppm_screens.dart';
import 'package:protoolbag_ppm/config/push_routing.dart';

/// Ppm push route table: every table entry must open a real screen of this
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
    ScreenResolver.addResolver(ppmResolve);
  });

  String route(Map<String, dynamic> d) => ppmNotificationRoute(d);

  test('mapped payloads open the Ppm routes', () {
    expect(route({'entity_type':'task','entity_id':id}), '/projects/my-work');
    expect(route({'entity_type':'project','entity_id':id}), '/projects');
    expect(route({'type':'sprint'}), '/projects/sprints');
  });

  test('every kind of work opens my work', () {
    for (final type in kPpmWorkTypes) {
      expect(route({'entity_type': type, 'entity_id': id}), '/projects/my-work',
          reason: type);
    }
  });

  test('every table route resolves to a screen the app can open', () {
    final routes = <String>{
      ...kPpmPushRoutes.listRoutes.values,
      for (final b in kPpmPushRoutes.entityRoutes.values) b(id)!,
    };
    for (final r in routes) {
      expect(PushRouting.defaultCanOpen(r), isTrue, reason: r);
    }
  });

  test('unknown type / empty payload open the notification list', () {
    expect(route({'type': 'no_such_type'}), '/notifications');
    expect(route({'entity_type': 'no_such', 'entity_id': id}), '/notifications');
    expect(route({}), '/notifications');
    expect(ppmNotificationRoute(null), '/notifications');
  });

  test('foreign-host link is ignored', () {
    expect(route({'action_url': 'https://evil.example.com/x'}),
        '/notifications');
  });
}
