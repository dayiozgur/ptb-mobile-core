import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _NoClient implements SupabaseClient {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

class _Store implements UserDeviceStore {
  final rows = <Map<String, dynamic>>[];
  bool fail = false;
  @override
  Future<void> upsert(Map<String, dynamic> row) async {
    if (fail) throw StateError('down');
    rows.add(row);
  }

  @override
  Future<void> deactivate(
      {required String token, required String userId}) async {}
}

void main() {
  late _Store store;
  late ApnsRegistrar apns;
  late List<String> events;
  late StreamSubscription<String> sub;

  setUp(() {
    store = _Store();
    apns = ApnsRegistrar(
        supabase: _NoClient(),
        store: store,
        userId: () => 'user-1',
        tenantId: () => 'tenant-1');
    events = [];
    sub = apns.tokenChanges.listen(events.add);
  });
  tearDown(() => sub.cancel());

  test('a new token is saved, then announced once', () async {
    await apns.saveTokenForTest('tok-1');
    await Future<void>.delayed(Duration.zero);
    expect(store.rows.length, 1);
    expect(apns.token, 'tok-1');
    expect(events, ['tok-1']);
  });

  test('the same token twice announces once', () async {
    await apns.saveTokenForTest('tok-1');
    await apns.saveTokenForTest('tok-1');
    await Future<void>.delayed(Duration.zero);
    expect(events, ['tok-1']);
  });

  test('a different token announces again', () async {
    await apns.saveTokenForTest('tok-1');
    await apns.saveTokenForTest('tok-2');
    await Future<void>.delayed(Duration.zero);
    expect(events, ['tok-1', 'tok-2']);
  });

  test('a failed save announces nothing (the push row does not exist yet)',
      () async {
    store.fail = true;
    await apns.saveTokenForTest('tok-1');
    await Future<void>.delayed(Duration.zero);
    expect(events, isEmpty);
    store.fail = false;
    await apns.saveTokenForTest('tok-1');
    await Future<void>.delayed(Duration.zero);
    expect(events, ['tok-1']);
  });
}
