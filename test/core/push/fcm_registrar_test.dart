// ignore_for_file: close_sinks
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _FakeGateway implements FcmGateway {
  bool supported = true;
  bool initOk = true;
  bool granted = true;
  int initCalls = 0;
  int permCalls = 0;
  String? token = 'tok-1';
  bool deleted = false;
  FcmMessage? initial;
  final refresh = StreamController<String>.broadcast();
  final fg = StreamController<FcmMessage>.broadcast();
  final opened = StreamController<FcmMessage>.broadcast();

  @override
  bool get isSupported => supported;
  @override
  Future<bool> initialize() async {
    initCalls++;
    return initOk;
  }

  @override
  Future<bool> requestPermission() async {
    permCalls++;
    return granted;
  }

  @override
  Future<String?> getToken() async => token;
  @override
  Future<void> deleteToken() async => deleted = true;
  @override
  Stream<String> get onTokenRefresh => refresh.stream;
  @override
  Stream<FcmMessage> get onForegroundMessage => fg.stream;
  @override
  Stream<FcmMessage> get onMessageOpened => opened.stream;
  @override
  Future<FcmMessage?> getInitialMessage() async => initial;
}

class _FakeStore implements UserDeviceStore {
  final upserts = <Map<String, dynamic>>[];
  final deactivated = <String>[];
  @override
  Future<void> upsert(Map<String, dynamic> row) async => upserts.add(row);
  @override
  Future<void> deactivate(
      {required String token, required String userId}) async {
    deactivated.add('$userId:$token');
  }
}

void main() {
  late _FakeGateway gw;
  late _FakeStore store;
  late List<PushNotificationData> taps;
  late List<PushNotificationData> shown;
  String? uid;
  var channels = 0;

  FcmRegistrar build() => FcmRegistrar(
        gateway: gw,
        store: store,
        userId: () => uid,
        tenantId: () => 'tenant-1',
        onTap: taps.add,
        showForeground: (m) async => shown.add(m),
        ensureChannels: () async => channels++,
        appId: () async => 'com.protoolbag.test',
      );

  setUp(() {
    gw = _FakeGateway();
    store = _FakeStore();
    taps = [];
    shown = [];
    uid = 'user-1';
    channels = 0;
  });

  test('register upserts an android row with the same columns as iOS', () async {
    await build().register();
    expect(channels, 1);
    expect(store.upserts, hasLength(1));
    final row = store.upserts.single;
    expect(row['platform'], 'android');
    expect(row['token'], 'tok-1');
    expect(row['user_id'], 'user-1');
    expect(row['tenant_id'], 'tenant-1');
    expect(row['environment'], 'production');
    expect(row['bundle_id'], 'com.protoolbag.test');
    expect(row['active'], true);
    expect(row.containsKey('updated_at'), isTrue);
    // exactly the iOS column set (no invented columns)
    expect(
        row.keys.toSet(),
        {
          'user_id',
          'tenant_id',
          'token',
          'platform',
          'environment',
          'bundle_id',
          'active',
          'updated_at'
        });
  });

  test('init failure (no google-services.json): no permission, no row, tried once',
      () async {
    gw.initOk = false;
    final r = build();
    await r.register();
    await r.register();
    expect(r.firebaseReady, isFalse);
    expect(gw.initCalls, 1);
    expect(gw.permCalls, 0);
    expect(store.upserts, isEmpty);
    await r.unregister(); // must not throw
    expect(gw.deleted, isFalse);
  });

  test('unsupported platform is a no-op (iOS keeps APNs)', () async {
    gw.supported = false;
    await build().register();
    expect(gw.initCalls, 0);
    expect(store.upserts, isEmpty);
  });

  test('permission denied -> no token row', () async {
    gw.granted = false;
    await build().register();
    expect(store.upserts, isEmpty);
  });

  test('no signed-in user -> nothing written', () async {
    uid = null;
    await build().register();
    expect(store.upserts, isEmpty);
  });

  test('token refresh upserts new token and deactivates the old one', () async {
    await build().register();
    gw.refresh.add('tok-2');
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(store.upserts.map((r) => r['token']), ['tok-1', 'tok-2']);
    expect(store.deactivated, ['user-1:tok-1']);
  });

  test('register twice does not duplicate listeners', () async {
    final r = build();
    await r.register();
    await r.register();
    gw.fg.add(const FcmMessage(id: 'm1', title: 'T', body: 'B'));
    await Future<void>.delayed(Duration.zero);
    expect(shown, hasLength(1));
  });

  test('sign-out deactivates the row, deletes the FCM token, stops listening',
      () async {
    final r = build();
    await r.register();
    await r.unregister();
    expect(store.deactivated, ['user-1:tok-1']);
    expect(gw.deleted, isTrue);
    expect(r.token, isNull);
    gw.fg.add(const FcmMessage(id: 'm2'));
    await Future<void>.delayed(Duration.zero);
    expect(shown, isEmpty);
  });

  test('tap (background + cold start) reaches the same handler as iOS', () async {
    gw.initial = const FcmMessage(
        id: 'c', title: 'Cold', data: {'entity_type': 'ticket', 'entity_id': '7'});
    await build().register();
    expect(taps.single.title, 'Cold');
    expect(taps.single.entityType, 'ticket');
    expect(taps.single.entityId, '7');
    gw.opened.add(const FcmMessage(
        id: 'b', data: {'action_url': '/fixflow/tickets/9'}));
    await Future<void>.delayed(Duration.zero);
    expect(taps, hasLength(2));
    expect(taps.last.data?['action_url'], '/fixflow/tickets/9');
  });

  test('foreground message is shown locally with its data', () async {
    await build().register();
    gw.fg.add(const FcmMessage(
        id: 'f', title: 'Hi', body: 'There', data: {'route': '/x'}));
    await Future<void>.delayed(Duration.zero);
    expect(shown.single.title, 'Hi');
    expect(shown.single.data?['route'], '/x');
    expect(shown.single.receivedInForeground, isTrue);
  });

  test('notification channels have i18n keys and no hard-coded Turkish', () {
    final tr = AppLocalizations.getTranslations(AppLocale.turkish);
    final en = AppLocalizations.getTranslations(AppLocale.english);
    final de = AppLocalizations.getTranslations(AppLocale.german);
    for (final c in NotificationChannel.all) {
      for (final k in [c.nameKey!, c.descriptionKey!]) {
        expect(tr.containsKey(k), isTrue, reason: k);
        expect(en.containsKey(k), isTrue, reason: k);
        expect(de.containsKey(k), isTrue, reason: k);
      }
      expect(c.localizedName((k) => en[k] ?? k), isNot(contains('Bildirim')));
      expect(c.localizedName((k) => k), c.name); // key unresolved -> neutral fallback
    }
    expect(NotificationChannel.byId('important')!.localizedName((k) => tr[k]!),
        'Önemli Bildirimler');
    expect(NotificationChannel.byId('nope'), isNull);
  });
}
