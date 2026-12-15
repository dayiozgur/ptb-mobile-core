import 'dart:async';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/logger.dart';
import 'fcm_gateway.dart';
import 'push_notification_service.dart';

/// Persists device rows (`user_devices`). Same table / conflict key as iOS.
abstract class UserDeviceStore {
  Future<void> upsert(Map<String, dynamic> row);
  Future<void> deactivate({required String token, required String userId});
}

class SupabaseUserDeviceStore implements UserDeviceStore {
  SupabaseUserDeviceStore(this._supabase);
  final SupabaseClient _supabase;

  @override
  Future<void> upsert(Map<String, dynamic> row) =>
      _supabase.from('user_devices').upsert(row, onConflict: 'token');

  @override
  Future<void> deactivate({required String token, required String userId}) =>
      _supabase
          .from('user_devices')
          .update({
            'active': false,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('token', token)
          .eq('user_id', userId);
}

/// **Android FCM kayıt yöneticisi** — iOS'taki `ApnsRegistrar`'ın Android karşılığı.
///
/// Akış: Firebase başlat (config yoksa → log + atla) → bildirim izni
/// (Android 13+) → FCM token → `user_devices` upsert (`platform = 'android'`,
/// iOS ile AYNI kolonlar + `onConflict: token`). Token yenilenirse yeniden
/// upsert; çıkışta satır `active=false` + FCM token silinir. Ön plandaki mesaj
/// yerel bildirim olarak gösterilir; dokunuş iOS ile aynı
/// [PushNotificationService.handleNotificationTap] hattına gider.
class FcmRegistrar {
  FcmRegistrar({
    required FcmGateway gateway,
    required UserDeviceStore store,
    required String? Function() userId,
    required String? Function() tenantId,
    required void Function(PushNotificationData tap) onTap,
    required Future<void> Function(PushNotificationData msg) showForeground,
    Future<void> Function()? ensureChannels,
    Future<String?> Function()? appId,
  })  : _gateway = gateway,
        _store = store,
        _userId = userId,
        _tenantId = tenantId,
        _onTap = onTap,
        _showForeground = showForeground,
        _ensureChannels = ensureChannels,
        _appId = appId ?? _packageName;

  final FcmGateway _gateway;
  final UserDeviceStore _store;
  final String? Function() _userId;
  final String? Function() _tenantId;
  final void Function(PushNotificationData) _onTap;
  final Future<void> Function(PushNotificationData) _showForeground;
  final Future<void> Function()? _ensureChannels;
  final Future<String?> Function() _appId;

  bool? _firebaseReady;
  bool _listening = false;
  String? _token;
  final _subs = <StreamSubscription<dynamic>>[];

  /// Last token saved for this device (tests / diagnostics).
  String? get token => _token;

  /// Firebase initialised? `null` = not tried yet; `false` = Android push off.
  bool? get firebaseReady => _firebaseReady;

  static Future<String?> _packageName() async =>
      (await PackageInfo.fromPlatform()).packageName;

  /// Login sonrası çağrılır (tenant biliniyorken); idempotent.
  Future<void> register() async {
    if (!_gateway.isSupported) return;
    try {
      _firebaseReady ??= await _gateway.initialize();
      if (_firebaseReady != true) return; // config yok → Android push kapalı
      await _ensureChannels?.call();
      final granted = await _gateway.requestPermission();
      if (!granted) {
        Logger.info('FCM: bildirim izni verilmedi, token kaydedilmedi');
        return;
      }
      _listen();
      final token = await _gateway.getToken();
      if (token != null && token.isNotEmpty) await _save(token);
      final initial = await _gateway.getInitialMessage();
      if (initial != null) _onTap(_toData(initial));
    } catch (e) {
      Logger.warning('FCM register hata: $e');
    }
  }

  void _listen() {
    if (_listening) return;
    _listening = true;
    _subs.add(_gateway.onTokenRefresh.listen((t) async {
      final old = _token;
      if (t.isEmpty || t == old) return;
      await _save(t);
      final uid = _userId();
      if (old != null && uid != null) {
        try {
          await _store.deactivate(token: old, userId: uid);
        } catch (_) {}
      }
    }));
    _subs.add(_gateway.onForegroundMessage.listen((m) {
      unawaited(_showForeground(_toData(m, foreground: true)));
    }));
    _subs.add(_gateway.onMessageOpened.listen((m) => _onTap(_toData(m))));
  }

  /// Foreground/local-notification tap (payload = FCM data map).
  void handleLocalTap(Map<String, dynamic> data) =>
      _onTap(PushNotificationData(id: '', title: '', body: '', data: data));

  PushNotificationData _toData(FcmMessage m, {bool foreground = false}) =>
      PushNotificationData(
        id: m.id ?? '',
        title: m.title ?? '',
        body: m.body ?? '',
        data: Map<String, dynamic>.from(m.data),
        receivedInForeground: foreground,
      );

  Future<void> _save(String token) async {
    final userId = _userId();
    if (userId == null) return;
    final appId = await _appId();
    try {
      await _store.upsert({
        'user_id': userId,
        'tenant_id': _tenantId(),
        'token': token,
        'platform': 'android',
        'environment': 'production',
        if (appId != null && appId.isNotEmpty) 'bundle_id': appId,
        'active': true,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      _token = token;
      Logger.info('FCM token kaydedildi (user_devices)');
    } catch (e) {
      Logger.warning('FCM token kaydı başarısız: $e');
    }
  }

  /// Çıkış: satırı pasifleştir, FCM token'ı sil (sonraki kullanıcı yeni token
  /// alır; eski kullanıcıya bildirim gitmez). Auth oturumu HENÜZ açıkken çağır.
  Future<void> unregister() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    _listening = false;
    if (_firebaseReady != true) return;
    final token = _token;
    final uid = _userId();
    try {
      if (token != null && uid != null) {
        await _store.deactivate(token: token, userId: uid);
      }
    } catch (e) {
      Logger.warning('FCM cihaz pasifleştirme başarısız: $e');
    }
    try {
      await _gateway.deleteToken();
    } catch (e) {
      Logger.warning('FCM token silinemedi: $e');
    }
    _token = null;
  }
}
