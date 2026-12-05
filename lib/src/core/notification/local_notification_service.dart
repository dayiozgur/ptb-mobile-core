import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../push/push_notification_service.dart'
    show NotificationChannel, PushNotificationPriority;
import '../utils/logger.dart';

/// **Cihaz (local) bildirimleri** — sunucu/push gerektirmez. PDKS giriş/çıkış
/// gibi olaylarda anında yerel bildirim gösterir.
///
/// iOS'ta izin çalışma-zamanında istenir ([requestPermission]); Android 13+ için
/// de bildirim izni istenir. Uygulama açılışında [init] çağrılmalı.
class LocalNotificationService {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  /// Kanal adı/açıklaması çevirisi (i18n anahtarı → metin). Verilmezse
  /// [NotificationChannel] İngilizce yedeği kullanılır.
  final String Function(String key)? translate;

  /// Yerel bildirime dokunuldu → payload (Android FCM ön-plan akışı; iOS'ta
  /// `show` payload göndermez, bu çağrı hiç tetiklenmez).
  void Function(Map<String, dynamic> data)? onTap;

  LocalNotificationService({this.translate});

  String _tr(String key) => translate?.call(key) ?? key;

  /// Android kanallarını (ad/açıklama aktif dilde) oluştur/güncelle.
  /// Idempotent; iOS'ta no-op. Kanal adları kullanıcı dilini izlesin diye
  /// dil değişince yeniden çağrılabilir.
  Future<void> ensureChannels() async {
    await init();
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android == null) return;
      for (final c in NotificationChannel.all) {
        await android.createNotificationChannel(_androidChannel(c));
      }
    } catch (e) {
      Logger.warning('Bildirim kanalları oluşturulamadı: $e');
    }
  }

  AndroidNotificationChannel _androidChannel(NotificationChannel c) =>
      AndroidNotificationChannel(
        c.id,
        c.localizedName(_tr),
        description: c.localizedDescription(_tr),
        importance: switch (c.priority) {
          PushNotificationPriority.low => Importance.low,
          PushNotificationPriority.normal => Importance.defaultImportance,
          PushNotificationPriority.high => Importance.high,
        },
        playSound: c.playSound,
        enableVibration: c.enableVibration,
        showBadge: c.showBadge,
      );

  void _onResponse(NotificationResponse r) {
    final payload = r.payload;
    final cb = onTap;
    if (payload == null || payload.isEmpty || cb == null) return;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        cb(decoded.map((k, v) => MapEntry(k.toString(), v)));
      }
    } catch (e) {
      Logger.warning('LocalNotification payload çözülemedi: $e');
    }
  }

  /// Eklentiyi başlat (idempotent). iOS izinleri burada İSTENMEZ — [requestPermission].
  Future<void> init() async {
    if (_initialized) return;
    try {
      const ios = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      const android =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      await _plugin.initialize(
        const InitializationSettings(iOS: ios, android: android),
        onDidReceiveNotificationResponse: _onResponse,
      );
      _initialized = true;
    } catch (e) {
      Logger.warning('LocalNotification init hata: $e');
    }
  }

  /// Bildirim iznini iste (iOS runtime prompt / Android 13+). Sonuç: verildi mi.
  Future<bool> requestPermission() async {
    await init();
    try {
      final ios = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      if (ios != null) {
        final granted = await ios.requestPermissions(
            alert: true, badge: true, sound: true);
        return granted ?? false;
      }
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) {
        final granted = await android.requestNotificationsPermission();
        return granted ?? false;
      }
    } catch (e) {
      Logger.warning('LocalNotification izin hata: $e');
    }
    return false;
  }

  /// Bir yerel bildirim göster. Kanal adı/açıklaması [channelId]'ye karşılık
  /// gelen [NotificationChannel]'dan i18n ile çözülür (bilinmeyen kimlik →
  /// `default`). [data] verilirse dokunuşta [onTap]'a döner (deep link).
  Future<void> show({
    required String title,
    required String body,
    int id = 0,
    String channelId = 'pdks',
    Map<String, dynamic>? data,
  }) async {
    await init();
    try {
      final c = NotificationChannel.byId(channelId) ??
          NotificationChannel.defaultChannel;
      final android = AndroidNotificationDetails(
        c.id,
        c.localizedName(_tr),
        channelDescription: c.localizedDescription(_tr),
        importance: Importance.high,
        priority: Priority.high,
      );
      const ios = DarwinNotificationDetails(
        presentAlert: true,
        presentBanner: true, // iOS 14+ ÖN-PLAN banner (presentAlert tek başına yetmez)
        presentList: true,   // iOS 14+ bildirim merkezinde listelenir
        presentBadge: true,
        presentSound: true,
      );
      await _plugin.show(
        id,
        title,
        body,
        NotificationDetails(android: android, iOS: ios),
        payload: data == null ? null : jsonEncode(data),
      );
    } catch (e) {
      Logger.warning('LocalNotification göster hata: $e');
    }
  }
}
