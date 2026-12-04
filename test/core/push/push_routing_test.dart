import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

void main() {
  const id = '00000000-0000-4000-8000-000000000001';
  final table = PushRouteTable(
    appHosts: const {'app.demo.protoolbag.com'},
    entityRoutes: {
      ...PushRouteTable.commonEntityRoutes,
      'deal': (i) => '/demo/deals/$i',
    },
    listRoutes: const {
      ...PushRouteTable.commonListRoutes,
      'deal': '/demo/deals',
    },
  );
  bool openAll(String r) => true;

  group('PushRouting.resolve', () {
    test('action_url wins when the app can open it', () {
      expect(
        PushRouting.resolve({'action_url': '/demo/deals/$id', 'route': '/x'},
            table,
            canOpen: openAll),
        '/demo/deals/$id',
      );
    });

    test('own https host reduced to path, foreign host ignored', () {
      expect(
        PushRouting.resolve(
            {'action_url': 'https://app.demo.protoolbag.com/demo/deals?x=1'},
            table,
            canOpen: openAll),
        '/demo/deals?x=1',
      );
      expect(
        PushRouting.resolve(
            {'action_url': 'https://evil.example.com/demo/deals'}, table,
            canOpen: openAll),
        PushRouting.notificationList,
      );
    });

    test('unopenable action_url falls back to entity table', () {
      expect(
        PushRouting.resolve(
            {
              'action_url': '/demo/proposals',
              'entity_type': 'deal',
              'entity_id': id,
            },
            table,
            canOpen: (r) => r != '/demo/proposals'),
        '/demo/deals/$id',
      );
    });

    test('entity type is case-insensitive; camelCase keys work', () {
      expect(
        PushRouting.resolve({'entityType': 'Deal', 'entityId': id}, table,
            canOpen: openAll),
        '/demo/deals/$id',
      );
    });

    test('unsafe entity id is not put into a route', () {
      expect(
        PushRouting.resolve(
            {'entity_type': 'deal', 'entity_id': '../../admin'}, table,
            canOpen: openAll),
        '/demo/deals',
      );
    });

    test('type without id uses the list route; notification type too', () {
      expect(
        PushRouting.resolve({'entity_type': 'deal'}, table, canOpen: openAll),
        '/demo/deals',
      );
      expect(
        PushRouting.resolve({'type': 'ACTION_REQUIRED'}, table,
            canOpen: openAll),
        '/workflow/approvals',
      );
    });

    test('common announcement rule', () {
      expect(
        PushRouting.resolve(
            {'entity_type': 'announcement', 'entity_id': id}, table,
            canOpen: openAll),
        '/announcements/$id',
      );
    });

    test('unknown / empty / null payload -> notification list', () {
      for (final d in <Map<String, dynamic>?>[
        null,
        {},
        {'entity_type': 'zzz', 'entity_id': id},
        {'route': '  '},
        {'type': 'whatever'},
      ]) {
        expect(PushRouting.resolve(d, table, canOpen: openAll),
            PushRouting.notificationList);
      }
    });

    test('a route the app cannot open is never returned', () {
      expect(
        PushRouting.resolve({'action_url': '/demo/deals/$id'}, table,
            canOpen: (r) => false),
        PushRouting.notificationList,
      );
    });
  });

  group('PushTapRouter', () {
    PushNotificationData tap(Map<String, dynamic> d) =>
        PushNotificationData(id: 'n1', data: d);

    test('signed in: opens immediately', () {
      final opened = <String>[];
      final r = PushTapRouter(
        table: table,
        canOpen: openAll,
        isSignedIn: () => true,
        open: (x) {
          opened.add(x);
          return true;
        },
      );
      r.handleTap(tap({'action_url': '/demo/deals/$id'}));
      expect(opened, ['/demo/deals/$id']);
      r.dispose();
    });

    test('cold start before sign-in: held, then opened after sign-in',
        () async {
      var signedIn = false;
      final changes = StreamController<bool>.broadcast();
      final opened = <String>[];
      final r = PushTapRouter(
        table: table,
        canOpen: openAll,
        isSignedIn: () => signedIn,
        signedInChanges: changes.stream,
        settleDelay: const Duration(milliseconds: 10),
        retryDelay: const Duration(milliseconds: 5),
        open: (x) {
          opened.add(x);
          return true;
        },
      );
      r.handleTap(tap({'entity_type': 'deal', 'entity_id': id}));
      expect(opened, isEmpty);
      expect(r.pendingRoute, '/demo/deals/$id');

      signedIn = true;
      changes.add(true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(opened, ['/demo/deals/$id']);
      expect(r.pendingRoute, isNull);
      r.dispose();
      await changes.close();
    });

    test('navigator not ready yet: retries until it opens', () async {
      var calls = 0;
      final r = PushTapRouter(
        table: table,
        canOpen: openAll,
        isSignedIn: () => true,
        retryDelay: const Duration(milliseconds: 5),
        open: (x) => ++calls >= 3,
      );
      r.handleTap(tap({'action_url': '/demo/deals'}));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(calls, 3);
      r.dispose();
    });

    test('unknown type opens the notification list', () {
      final opened = <String>[];
      final r = PushTapRouter(
        table: table,
        canOpen: openAll,
        isSignedIn: () => true,
        open: (x) {
          opened.add(x);
          return true;
        },
      );
      r.handleTap(tap({'type': 'nope'}));
      expect(opened, [PushRouting.notificationList]);
      r.dispose();
    });
  });
}
