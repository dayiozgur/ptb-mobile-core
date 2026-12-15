import 'dart:io' show Platform;

import '../di/service_locator.dart';
import 'apns_registrar.dart';
import 'fcm_registrar.dart';

/// **Platform-nötr push kaydı.** iOS → [ApnsRegistrar] (çıkışta satır pasifleştirilir), Android →
/// [FcmRegistrar] (Firebase config yoksa sessizce atlanır). Diğer platformlar
/// no-op. UI yalnız bunu çağırır.
class PushRegistrar {
  PushRegistrar({
    required ApnsRegistrar apns,
    required FcmRegistrar Function() fcm,
    bool? isAndroid,
  })  : _apns = apns,
        _fcm = fcm,
        _isAndroid = isAndroid ?? Platform.isAndroid;

  final ApnsRegistrar _apns;
  final FcmRegistrar Function() _fcm;
  final bool _isAndroid;

  /// New push tokens that arrive after [register] (iOS: APNs hands the token out
  /// later). Android: empty (the FCM token is read directly).
  Stream<String> get tokenChanges =>
      _isAndroid ? const Stream<String>.empty() : _apns.tokenChanges;

  /// Login sonrası (tenant biliniyorken).
  Future<void> register() async {
    if (_isAndroid) {
      await _fcm().register();
    } else {
      // iOS (ve eski davranış: diğer platformda kanal yok → sessiz no-op).
      await _apns.register();
    }
  }

  /// Push token saved for this device in this run (null until the platform
  /// handed one out). The device registry sends it so the server can link
  /// the registry row to the push row; it is not stored there.
  String? get token {
    try {
      return _isAndroid ? _fcm().token : _apns.token;
    } catch (_) {
      return null;
    }
  }

  /// Çıkıştan ÖNCE (oturum açıkken): cihaz satırı `active=false`.
  Future<void> unregister() async {
    if (_isAndroid) {
      await _fcm().unregister();
    } else {
      await _apns.unregister();
    }
  }
}

PushRegistrar get pushRegistrar => sl<PushRegistrar>();
