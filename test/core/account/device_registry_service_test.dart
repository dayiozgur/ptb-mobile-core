import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// Device registry client (account-devices contract v1). Ids and tokens are
/// short placeholders; a token-shaped value is built at run time only.
class _FakeApi implements DeviceRegistryApi {
  final List<Map<String, dynamic>> posts = [];
  final List<DeviceApiResponse> replies = [];
  DeviceApiResponse fallback =
      const DeviceApiResponse(200, {'ok': true, 'device_id': 'dev-1', 'outcome': 'new'});
  Object? postError;
  Object? refreshResult = true; // bool or an exception to throw
  int refreshCalls = 0;
  Object? listResult = <Map<String, dynamic>>[];
  final List<(String, String?)> labels = [];
  bool labelResult = true;

  @override
  Future<DeviceApiResponse> post(Map<String, dynamic> body) async {
    posts.add(Map<String, dynamic>.from(body));
    if (postError != null) throw postError!;
    return replies.isNotEmpty ? replies.removeAt(0) : fallback;
  }

  @override
  Future<bool> refreshSession() async {
    refreshCalls++;
    final r = refreshResult;
    if (r is bool) return r;
    throw r!;
  }

  @override
  Future<List<Map<String, dynamic>>> listMine() async {
    final r = listResult;
    if (r is List<Map<String, dynamic>>) return r;
    throw r!;
  }

  @override
  Future<bool> setLabel(String deviceId, String? label) async {
    labels.add((deviceId, label));
    return labelResult;
  }
}

class _FakeInfo implements DeviceInfoSource {
  DeviceDescription? value = const DeviceDescription(
      platform: 'ios', osName: 'iOS', osVersion: '18.1.2', modelFamily: 'iPhone 15');

  @override
  Future<DeviceDescription?> describe() async => value;
}

String _token(String sessionId) {
  String seg(Map<String, Object> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return [seg({'alg': 'none'}), seg({'session_id': sessionId}), 'sig'].join('.');
}

void main() {
  late _FakeApi api;
  late InMemoryDeviceKeyStore keys;
  late _FakeInfo info;
  late DateTime now;
  String? user;
  String? session;
  String? push;
  late int signOuts;

  DeviceRegistryService build() => DeviceRegistryService(
        api: api,
        keyStore: keys,
        info: info,
        userId: () => user,
        accessToken: () => session == null ? null : _token(session!),
        appCode: () => 'FIXFLOW',
        appVersion: () async => '3.2.1',
        pushToken: () => push,
        signOut: () async => signOuts++,
        clock: () => now,
      );

  setUp(() {
    api = _FakeApi();
    keys = InMemoryDeviceKeyStore();
    info = _FakeInfo();
    now = DateTime.utc(2026, 12, 5, 20);
    user = 'user-1';
    session = 'sess-1';
    push = null;
    signOuts = 0;
  });

  group('helpers', () {
    test('install key: CSPRNG, contract alphabet, 43 characters, unique', () {
      final a = generateDeviceKey();
      final b = generateDeviceKey();
      expect(kDeviceKeyPattern.hasMatch(a), isTrue);
      expect(a.length, 43);
      expect(a, isNot(b));
    });

    test('session id is read from the token payload', () {
      expect(sessionIdOfAccessToken(_token('abc')), 'abc');
      expect(sessionIdOfAccessToken('not-a-token'), isNull);
      expect(sessionIdOfAccessToken(null), isNull);
    });

    test('iPhone identifiers map to a generation family, never the id', () {
      expect(iosModelFamily('iPhone15,4', 'iPhone'), 'iPhone 15');
      expect(iosModelFamily('iPhone16,2', 'iPhone'), 'iPhone 15');
      expect(iosModelFamily('iPhone15,2', 'iPhone'), 'iPhone 14');
      expect(iosModelFamily('iPhone14,6', 'iPhone'), 'iPhone SE');
      expect(iosModelFamily('iPhone17,1', 'iPhone'), 'iPhone 16');
      expect(iosModelFamily('iPhone99,1', 'iPhone'), 'iPhone');
      expect(iosModelFamily('iPad13,4', 'iPad'), 'iPad');
      expect(iosModelFamily('arm64', 'iPhone'), 'iPhone');
      expect(iosModelFamily(null, null), 'iPhone');
    });

    test('Android model name gets the manufacturer once', () {
      expect(androidModelFamily('Google', 'Pixel 8'), 'Google Pixel 8');
      expect(androidModelFamily('samsung', 'SM-S918B'), 'Samsung SM-S918B');
      expect(androidModelFamily('OnePlus', 'OnePlus 12'), 'OnePlus 12');
      expect(androidModelFamily(null, null), 'Android');
    });

    test('OS version from the platform string', () {
      expect(osVersionFromPlatformString('Version 18.1 (Build 22B83)'), '18.1');
      expect(osVersionFromPlatformString(''), isNull);
    });
  });

  group('register', () {
    test('sends only the contract fields; the key is created once and kept',
        () async {
      push = 'push-1';
      final svc = build();
      expect(await svc.start(), DeviceRegistrationOutcome.registered);
      final body = api.posts.single;
      expect(body.keys.toSet(), {
        'action', 'device_key', 'platform', 'os_name', 'os_version',
        'model_family', 'app_code', 'app_version', 'push_token',
      });
      expect(body['action'], 'register');
      expect(body['platform'], 'ios');
      expect(body['model_family'], 'iPhone 15');
      expect(body['app_code'], 'FIXFLOW');
      expect(body['push_token'], 'push-1');
      expect(kDeviceKeyPattern.hasMatch(body['device_key'] as String), isTrue);
      expect(keys.key, body['device_key']);
      expect(await svc.currentDeviceId(), 'dev-1');

      // Next run (another user on the same install): same key.
      user = 'user-2';
      await svc.registerNow(force: true);
      expect(api.posts.last['device_key'], keys.key);
      svc.dispose();
    });

    test('no push token → the field is left out', () async {
      final svc = build();
      await svc.start();
      expect(api.posts.single.containsKey('push_token'), isFalse);
      svc.dispose();
    });

    test('resume is throttled; a new session or force registers again',
        () async {
      final svc = build();
      await svc.start();
      now = now.add(const Duration(minutes: 10));
      expect(await svc.registerNow(), DeviceRegistrationOutcome.skipped);
      expect(api.posts, hasLength(1));

      now = now.add(const Duration(minutes: 25));
      expect(await svc.registerNow(), DeviceRegistrationOutcome.registered);
      expect(api.posts, hasLength(2));

      session = 'sess-2';
      expect(await svc.registerNow(), DeviceRegistrationOutcome.registered);
      expect(api.posts, hasLength(3));

      expect(await svc.registerNow(force: true),
          DeviceRegistrationOutcome.registered);
      expect(api.posts, hasLength(4));
      svc.dispose();
    });

    test('nobody signed in / unsupported platform → nothing is sent', () async {
      user = null;
      final svc = build();
      expect(await svc.start(), DeviceRegistrationOutcome.skipped);
      user = 'user-1';
      info.value = null;
      expect(await svc.registerNow(force: true),
          DeviceRegistrationOutcome.skipped);
      expect(api.posts, isEmpty);
      svc.dispose();
    });
  });

  group('feature detection', () {
    test('404 (function not deployed): silent, not asked again for 6 hours',
        () async {
      api.fallback = const DeviceApiResponse(404, null);
      final svc = build();
      expect(await svc.start(), DeviceRegistrationOutcome.notAvailable);
      now = now.add(const Duration(hours: 2));
      expect(await svc.registerNow(force: true),
          DeviceRegistrationOutcome.notAvailable);
      expect(api.posts, hasLength(1));
      now = now.add(const Duration(hours: 5));
      await svc.registerNow(force: true);
      expect(api.posts, hasLength(2));
      expect(signOuts, 0);
      svc.dispose();
    });

    test('{available: false} (table not there yet) → not available', () async {
      api.fallback =
          const DeviceApiResponse(200, {'ok': false, 'available': false});
      final svc = build();
      expect(await svc.start(), DeviceRegistrationOutcome.notAvailable);
      expect(await svc.currentDeviceId(), isNull);
      svc.dispose();
    });

    test('no_tenant / 429 / network error → failed, never a sign-out',
        () async {
      final svc = build();
      api.replies.add(const DeviceApiResponse(200, {'ok': false, 'error': 'no_tenant'}));
      expect(await svc.start(), DeviceRegistrationOutcome.failed);
      api.replies.add(const DeviceApiResponse(429, {'error': 'rate_limited'}));
      expect(await svc.registerNow(force: true), DeviceRegistrationOutcome.failed);
      api.postError = Exception('offline');
      expect(await svc.registerNow(force: true), DeviceRegistrationOutcome.failed);
      expect(signOuts, 0);
      svc.dispose();
    });
  });

  group('remote sign-out', () {
    test('{revoked: true} → local sign-out, event, state forgotten', () async {
      final svc = build();
      await svc.start();
      expect(await svc.currentDeviceId(), 'dev-1');
      final events = <void>[];
      final sub = svc.revokedStream.listen(events.add);

      api.replies.add(const DeviceApiResponse(200, {'ok': true, 'revoked': true}));
      expect(await svc.registerNow(force: true), DeviceRegistrationOutcome.revoked);
      await Future<void>.delayed(Duration.zero);
      expect(signOuts, 1);
      expect(events, hasLength(1));
      expect(keys.states, isEmpty);
      expect(keys.key, isNotNull, reason: 'the install key survives sign-out');
      await sub.cancel();
      svc.dispose();
    });

    test('401 and the session cannot be refreshed → local sign-out', () async {
      api.fallback = const DeviceApiResponse(401, {'error': 'Unauthorized'});
      api.refreshResult = false;
      final svc = build();
      expect(await svc.start(), DeviceRegistrationOutcome.revoked);
      expect(signOuts, 1);
      svc.dispose();
    });

    test('401, refresh works → one retry, registered', () async {
      api.replies.add(const DeviceApiResponse(401, {'error': 'Unauthorized'}));
      final svc = build();
      expect(await svc.start(), DeviceRegistrationOutcome.registered);
      expect(api.refreshCalls, 1);
      expect(api.posts, hasLength(2));
      expect(signOuts, 0);
      svc.dispose();
    });

    test('401 while offline (refresh throws) → failed, still signed in',
        () async {
      api.fallback = const DeviceApiResponse(401, {'error': 'Unauthorized'});
      api.refreshResult = Exception('offline');
      final svc = build();
      expect(await svc.start(), DeviceRegistrationOutcome.failed);
      expect(signOuts, 0);
      svc.dispose();
    });
  });

  group('list / rename / revoke', () {
    test('list parses own rows; missing table → not available; error → failed',
        () async {
      final svc = build();
      api.listResult = [
        {
          'id': 'dev-1', 'platform': 'ios', 'model_family': 'iPhone 15',
          'label': null, 'os_name': 'iOS', 'os_major': '18',
          'last_seen_at': '2026-12-05T19:00:00Z', 'revoked_at': null,
        },
      ];
      final r = await svc.listMine();
      expect(r.status, DeviceListStatus.available);
      expect(r.devices.single.displayName, 'iPhone 15');
      expect(r.devices.single.isRevoked, isFalse);

      api.listResult = const DeviceRegistryNotAvailable();
      expect((await svc.listMine()).status, DeviceListStatus.notAvailable);
      api.listResult = Exception('boom');
      expect((await svc.listMine()).status, DeviceListStatus.failed);
      svc.dispose();
    });

    test('rename trims, empty clears, long names are cut to 60', () async {
      final svc = build();
      await svc.rename('dev-1', '  Work phone ');
      await svc.rename('dev-1', '   ');
      await svc.rename('dev-1', 'x' * 80);
      expect(api.labels[0], ('dev-1', 'Work phone'));
      expect(api.labels[1], ('dev-1', null));
      expect(api.labels[2].$2!.length, 60);
      svc.dispose();
    });

    test('revoke maps the contract answers', () async {
      final svc = build();
      Future<DeviceRevokeResult> answer(DeviceApiResponse r) {
        api.replies.add(r);
        return svc.revoke('dev-2');
      }

      expect(await answer(const DeviceApiResponse(200, {'ok': true, 'already': false, 'sessions_ended': 1})),
          DeviceRevokeResult.ok);
      expect(api.posts.last, {'action': 'revoke', 'device_id': 'dev-2'});
      expect(await answer(const DeviceApiResponse(200, {'ok': true, 'already': true})),
          DeviceRevokeResult.already);
      expect(await answer(const DeviceApiResponse(200, {'ok': false, 'available': false})),
          DeviceRevokeResult.notAvailable);
      expect(await answer(const DeviceApiResponse(403, {'error': 'forbidden'})),
          DeviceRevokeResult.forbidden);
      expect(await answer(const DeviceApiResponse(404, {'error': 'not_found'})),
          DeviceRevokeResult.notFound);
      expect(await answer(const DeviceApiResponse(404, null)),
          DeviceRevokeResult.notAvailable);
      expect(await answer(const DeviceApiResponse(500, null)),
          DeviceRevokeResult.failed);
      svc.dispose();
    });
  });

  group('My devices screen', () {
    Map<String, dynamic> row(String id, String model, {String? revoked}) => {
          'id': id, 'platform': id == 'web-1' ? 'web' : 'android',
          'model_family': model, 'os_name': 'Android', 'os_major': '15',
          'app_code': 'CRM', 'app_version': '1.0.0',
          'last_seen_at': '2026-12-05T19:00:00Z', 'revoked_at': revoked,
        };

    testWidgets('marks this device; signs another device out after confirm',
        (tester) async {
      final svc = build();
      await svc.registerNow(force: true); // this device = dev-1
      api.listResult = [
        row('dev-1', 'Google Pixel 8'),
        row('dev-2', 'Samsung SM-S918B'),
        row('dev-3', 'Old phone', revoked: '2026-12-01T10:00:00Z'),
      ];
      await tester.pumpWidget(MaterialApp(home: MyDevicesScreen(service: svc)));
      await tester.pumpAndSettle();

      expect(find.text('Google Pixel 8'), findsOneWidget);
      expect(find.byKey(const ValueKey('device-current')), findsOneWidget);
      expect(find.byKey(const ValueKey('device-sign-out-dev-1')), findsNothing,
          reason: 'this device signs out through the normal sign-out');
      expect(find.byKey(const ValueKey('device-sign-out-dev-3')), findsNothing,
          reason: 'already signed out');

      api.replies.add(const DeviceApiResponse(200, {'ok': true, 'already': false}));
      await tester.tap(find.byKey(const ValueKey('device-sign-out-dev-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('devices.sign_out.confirm')));
      await tester.pumpAndSettle();
      expect(api.posts.last, {'action': 'revoke', 'device_id': 'dev-2'});
      expect(signOuts, 0);
      svc.dispose();
    });

    testWidgets('server side not deployed → explanation only', (tester) async {
      final svc = build();
      api.listResult = const DeviceRegistryNotAvailable();
      await tester.pumpWidget(MaterialApp(home: MyDevicesScreen(service: svc)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('devices-not-available')), findsOneWidget);
      svc.dispose();
    });

    testWidgets('rename saves the typed name', (tester) async {
      final svc = build();
      api.listResult = [row('dev-2', 'Samsung SM-S918B')];
      await tester.pumpWidget(MaterialApp(home: MyDevicesScreen(service: svc)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('device-rename-dev-2')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('devices.rename.field')), 'Tablet');
      await tester.tap(find.byKey(const ValueKey('devices.rename.save')));
      await tester.pumpAndSettle();
      expect(api.labels.single, ('dev-2', 'Tablet'));
      svc.dispose();
    });
  });

  group('push token that arrives after the first registration', () {
    late StreamController<String> tokens;

    DeviceRegistryService buildWithTokens() => DeviceRegistryService(
          api: api,
          keyStore: keys,
          info: info,
          userId: () => user,
          accessToken: () => session == null ? null : _token(session!),
          appCode: () => 'FIXFLOW',
          appVersion: () async => '3.2.1',
          pushToken: () => push,
          pushTokenChanges: tokens.stream,
          signOut: () async => signOuts++,
          clock: () => now,
        );

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    setUp(() => tokens = StreamController<String>.broadcast());
    tearDown(() => tokens.close());

    test('token known before start: first register carries it, the event adds nothing',
        () async {
      push = 'push-1';
      final svc = buildWithTokens();
      await svc.start();
      expect(api.posts.single['push_token'], 'push-1');
      tokens.add('push-1');
      await settle();
      expect(api.posts.length, 1);
      svc.stop();
      svc.dispose();
    });

    test('token arrives after start: one more register, outside the throttle',
        () async {
      final svc = buildWithTokens();
      await svc.start();
      expect(api.posts.single.containsKey('push_token'), isFalse);
      now = now.add(const Duration(minutes: 1)); // inside the 30 minute window
      push = 'push-2';
      tokens.add('push-2');
      await settle();
      await settle();
      expect(api.posts.length, 2);
      expect(api.posts.last['push_token'], 'push-2');
      svc.stop();
      svc.dispose();
    });

    test('the same token twice: no second call', () async {
      final svc = buildWithTokens();
      await svc.start();
      push = 'push-2';
      tokens.add('push-2');
      await settle();
      await settle();
      expect(api.posts.length, 2);
      tokens.add('push-2');
      await settle();
      await settle();
      expect(api.posts.length, 2);
      svc.stop();
      svc.dispose();
    });

    test('after stop the event is ignored', () async {
      final svc = buildWithTokens();
      await svc.start();
      svc.stop();
      push = 'push-3';
      tokens.add('push-3');
      await settle();
      expect(api.posts.length, 1);
      svc.dispose();
    });
  });
}
