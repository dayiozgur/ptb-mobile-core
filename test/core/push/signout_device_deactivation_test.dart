import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _NoClient implements SupabaseClient {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

class _Store implements UserDeviceStore {
  final deactivated = <String>[];
  bool fail = false;
  @override
  Future<void> upsert(Map<String, dynamic> row) async {}
  @override
  Future<void> deactivate(
      {required String token, required String userId}) async {
    if (fail) throw StateError('down');
    deactivated.add('$userId:$token');
  }
}

class _FakeFcm implements FcmRegistrar {
  int unregisters = 0;
  @override
  Future<void> unregister() async => unregisters++;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

void main() {
  late _Store store;
  String? uid;

  ApnsRegistrar apns() => ApnsRegistrar(
        supabase: _NoClient(),
        store: store,
        userId: () => uid,
      );

  setUp(() {
    store = _Store();
    uid = 'user-1';
  });

  group('ApnsRegistrar.unregister (iOS)', () {
    test('marks the remembered token inactive for the signed-in user', () async {
      final a = apns()..rememberTokenForTest('apns-tok');
      await a.unregister();
      expect(store.deactivated, ['user-1:apns-tok']);
    });

    test('is a no-op without a token or user, and only fires once', () async {
      await apns().unregister();
      uid = null;
      final a = apns()..rememberTokenForTest('t');
      await a.unregister();
      expect(store.deactivated, isEmpty);

      uid = 'user-1';
      final b = apns()..rememberTokenForTest('t');
      await b.unregister();
      await b.unregister();
      expect(store.deactivated, ['user-1:t']);
    });

    test('store failure does not throw (sign-out must continue)', () async {
      store.fail = true;
      final a = apns()..rememberTokenForTest('t');
      await a.unregister();
      expect(store.deactivated, isEmpty);
    });
  });

  group('PushRegistrar.unregister routing', () {
    test('iOS path deactivates through APNs, not FCM', () async {
      final fcm = _FakeFcm();
      final a = apns()..rememberTokenForTest('apns-tok');
      final r = PushRegistrar(apns: a, fcm: () => fcm, isAndroid: false);
      await r.unregister();
      expect(store.deactivated, ['user-1:apns-tok']);
      expect(fcm.unregisters, 0);
    });

    test('Android path uses FCM, leaves APNs alone', () async {
      final fcm = _FakeFcm();
      final a = apns()..rememberTokenForTest('apns-tok');
      final r = PushRegistrar(apns: a, fcm: () => fcm, isAndroid: true);
      await r.unregister();
      expect(fcm.unregisters, 1);
      expect(store.deactivated, isEmpty);
    });
  });
}
