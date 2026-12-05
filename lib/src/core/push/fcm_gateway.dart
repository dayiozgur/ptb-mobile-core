import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import '../utils/logger.dart';

/// Platform-neutral view of one FCM message (no Firebase types leak out).
class FcmMessage {
  const FcmMessage({this.id, this.title, this.body, this.data = const {}});

  final String? id;
  final String? title;
  final String? body;

  /// FCM `data` map (string values). Same top-level custom keys the iOS APNs
  /// payload carries (`route`, `action_url`, `entity_type`, `entity_id`, `type`).
  final Map<String, dynamic> data;
}

/// Thin seam over `firebase_core` + `firebase_messaging` so [FcmRegistrar] is
/// unit-testable with a fake and so Firebase is only touched on Android.
abstract class FcmGateway {
  /// True where this gateway should run (Android). iOS keeps APNs.
  bool get isSupported;

  /// Initialise Firebase. `false` (never throws) when the app has no
  /// `google-services.json` -> Android push is skipped.
  Future<bool> initialize();

  /// Android 13+ `POST_NOTIFICATIONS` runtime prompt. `true` = granted.
  Future<bool> requestPermission();

  Future<String?> getToken();
  Future<void> deleteToken();
  Stream<String> get onTokenRefresh;

  /// Messages received while the app is in the foreground.
  Stream<FcmMessage> get onForegroundMessage;

  /// Notification tapped while the app was in the background.
  Stream<FcmMessage> get onMessageOpened;

  /// Notification tapped while the app was terminated (cold start).
  Future<FcmMessage?> getInitialMessage();
}

/// Real Firebase-backed gateway (Android only).
class FirebaseFcmGateway implements FcmGateway {
  FirebaseMessaging? _fm;

  @override
  bool get isSupported => Platform.isAndroid;

  @override
  Future<bool> initialize() async {
    try {
      if (Firebase.apps.isEmpty) {
        // No explicit options: native config from google-services.json. When
        // the file is absent (no google-services plugin) this throws.
        await Firebase.initializeApp();
      }
      _fm = FirebaseMessaging.instance;
      return true;
    } catch (e) {
      Logger.warning('Firebase başlatılamadı (google-services.json yok?): $e');
      return false;
    }
  }

  FirebaseMessaging get _m => _fm ?? (throw StateError('Firebase not ready'));

  @override
  Future<bool> requestPermission() async {
    final s = await _m.requestPermission();
    return s.authorizationStatus == AuthorizationStatus.authorized ||
        s.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> getToken() => _m.getToken();

  @override
  Future<void> deleteToken() => _m.deleteToken();

  @override
  Stream<String> get onTokenRefresh => _m.onTokenRefresh;

  FcmMessage _map(RemoteMessage m) => FcmMessage(
        id: m.messageId,
        title: m.notification?.title,
        body: m.notification?.body,
        data: Map<String, dynamic>.from(m.data),
      );

  @override
  Stream<FcmMessage> get onForegroundMessage =>
      FirebaseMessaging.onMessage.map(_map);

  @override
  Stream<FcmMessage> get onMessageOpened =>
      FirebaseMessaging.onMessageOpenedApp.map(_map);

  @override
  Future<FcmMessage?> getInitialMessage() async {
    final m = await _m.getInitialMessage();
    return m == null ? null : _map(m);
  }
}
