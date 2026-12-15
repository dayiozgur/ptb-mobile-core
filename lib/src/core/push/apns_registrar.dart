import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../tenant/tenant_service.dart';
import '../utils/logger.dart';
import 'fcm_registrar.dart' show SupabaseUserDeviceStore, UserDeviceStore;
import 'push_notification_service.dart';

/// **APNs kayıt yöneticisi** — saf Apple push (Firebase/FCM YOK).
///
/// iOS native `ptb/apns` MethodChannel'ıyla konuşur: `register` → izin iste +
/// `registerForRemoteNotifications`; native `onToken` ile APNs device-token'ı
/// geri gelir → `user_devices` tablosuna upsert edilir (gönderim EF buradan okur).
///
/// Android'de kanal yoktur → `register` sessizce no-op (ileride FCM eklenebilir).
/// Login sonrası (tenant biliniyorken) [register] çağrılır.
class ApnsRegistrar {
  static const _channel = MethodChannel('ptb/apns');
  final UserDeviceStore _store;
  final String? Function()? _userIdOverride;
  final String? Function()? _tenantIdOverride;
  bool _handlerSet = false;
  String? _token;

  /// Last APNs token saved for this device (device registry links it).
  String? get token => _token;

  /// Last token announced on [tokenChanges] (saved to `user_devices`).
  String? _announced;
  final StreamController<String> _tokenChanges =
      StreamController<String>.broadcast();

  /// Fires once for each NEW APNs token after it was saved to `user_devices`
  /// (the token arrives from iOS after [register] returned). The device
  /// registry listens and re-registers so the server can link the push row.
  /// The same token arriving again does not fire.
  Stream<String> get tokenChanges => _tokenChanges.stream;

  /// [store] / [userId] yalnız test içindir (sahte istemci); üretimde Supabase.
  ApnsRegistrar({
    required SupabaseClient supabase,
    UserDeviceStore? store,
    String? Function()? userId,
    String? Function()? tenantId,
  })  : _store = store ?? SupabaseUserDeviceStore(supabase),
        _userIdOverride = userId,
        _tenantIdOverride = tenantId;

  /// Yalnız test: native `onToken` geldi gibi kaydet.
  @visibleForTesting
  Future<void> saveTokenForTest(String token) => _saveToken(token);

  /// Yalnız test: native'den token gelmiş gibi hatırla.
  @visibleForTesting
  void rememberTokenForTest(String token) => _token = token;

  String? _currentUserId() =>
      _userIdOverride != null ? _userIdOverride() : authService.currentUser?.id;

  /// Çıkış: bu cihazın APNs satırını `active=false` yap (önceki kullanıcıya
  /// bildirim gitmesin). Auth oturumu HENÜZ açıkken çağır. Token bilinmiyorsa
  /// (henüz native'den gelmedi) yapılacak bir şey yok; hata fırlatmaz.
  Future<void> unregister() async {
    final token = _token;
    final uid = _currentUserId();
    _token = null;
    _announced = null;
    if (token == null || uid == null) return;
    try {
      await _store.deactivate(token: token, userId: uid);
    } catch (e) {
      Logger.warning('APNs cihaz pasifleştirme başarısız: $e');
    }
  }

  /// Push iznini iste + APNs kaydını başlat. Token native'den `onToken` ile gelir.
  Future<void> register() async {
    if (!_handlerSet) {
      _channel.setMethodCallHandler(_onNativeCall);
      _handlerSet = true;
    }
    try {
      final granted = await _channel.invokeMethod<bool>('register');
      Logger.info('APNs register izni: $granted');
    } on MissingPluginException {
      // iOS-dışı platform (kanal yok) → sessiz.
    } catch (e) {
      Logger.warning('APNs register hata: $e');
    }
  }

  Future<void> _onNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onToken':
        // Yeni format: {token, bundleId}. Eski format (düz String) geriye-uyumlu.
        String? token;
        String? bundleId;
        final args = call.arguments;
        if (args is Map) {
          token = args['token'] as String?;
          bundleId = args['bundleId'] as String?;
        } else if (args is String) {
          token = args;
        }
        if (token != null && token.isNotEmpty) await _saveToken(token, bundleId);
        break;
      case 'onNotificationTap':
        // Kullanıcı bildirime tıkladı → payload'ı (aps + custom route/entityId)
        // PushNotificationService'e ilet; deep-link köprüsü ekranı açar.
        final args = call.arguments;
        if (args is Map) {
          _dispatchTap(
              args.map((k, v) => MapEntry(k.toString(), v)).cast<String, dynamic>());
        }
        break;
      case 'onError':
        Logger.warning('APNs kayıt hatası (native): ${call.arguments}');
        break;
    }
  }

  /// Native APNs userInfo'sunu [PushNotificationData]'ya çevirip tap'i dağıtır.
  /// Başlık/gövde `aps.alert`'ten; yönlendirme verisi (`route`/`entityId`/
  /// `type`) top-level custom anahtarlardan (`data`'ya konur → deep-link).
  void _dispatchTap(Map<String, dynamic> userInfo) {
    String? title;
    String? body;
    final aps = userInfo['aps'];
    if (aps is Map) {
      final alert = aps['alert'];
      if (alert is Map) {
        title = alert['title']?.toString();
        body = alert['body']?.toString();
      } else if (alert is String) {
        body = alert;
      }
    }
    final data = <String, dynamic>{};
    userInfo.forEach((k, v) {
      if (k != 'aps') data[k] = v;
    });

    final n = PushNotificationData(
      id: userInfo['id']?.toString() ?? '',
      title: title ?? '',
      body: body ?? '',
      data: data,
    );
    sl<PushNotificationService>().handleNotificationTap(n);
  }

  /// Token'ı user_devices'a upsert (token benzersiz → aynı cihaz güncellenir).
  Future<void> _saveToken(String token, [String? bundleId]) async {
    final userId = _currentUserId();
    if (userId == null) return;
    final tenantId = _tenantIdOverride != null
        ? _tenantIdOverride()
        : sl<TenantService>().currentTenantId;
    try {
      _token = token;
      await _store.upsert({
        'user_id': userId,
        'tenant_id': tenantId,
        'token': token,
        'platform': 'ios',
        'environment': 'production',
        if (bundleId != null && bundleId.isNotEmpty) 'bundle_id': bundleId,
        'active': true,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      _token = token;
      Logger.info('APNs token kaydedildi (user_devices)');
      if (token != _announced) {
        _announced = token;
        if (!_tokenChanges.isClosed) _tokenChanges.add(token);
      }
    } catch (e) {
      Logger.warning('APNs token kaydı başarısız: $e');
    }
  }
}

/// Convenience getter.
ApnsRegistrar get apnsRegistrar => sl<ApnsRegistrar>();
