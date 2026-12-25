import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// **URL aksiyonları** — `tel:` / `mailto:` / harici URL açma. BuildContext'siz
/// saf yardımcı; başarı `bool` döner (çağıran gerekirse SnackBar gösterir).
/// Önceden CRM kişi-detayına gömülüydü; her platform (PHR çalışan-ara, PMS
/// saha/sağlayıcı-ara, PPM) kullanabilsin diye çekirdeğe alındı.
class UrlActions {
  UrlActions._();

  static Future<bool> _launch(String uri) async {
    try {
      return await launchUrl(
        Uri.parse(uri),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }

  /// Telefon çevir (tel:).
  static Future<bool> dialPhone(String phone) => _launch('tel:${phone.trim()}');

  /// E-posta oluştur (mailto:).
  static Future<bool> sendEmail(String email) =>
      _launch('mailto:${email.trim()}');

  /// Harici URL aç.
  static Future<bool> openUrl(String url) => _launch(url.trim());

  /// Şema dahil ham uri aç (tel:/mailto:/https: …).
  static Future<bool> openUri(String uri) => _launch(uri);
}

/// A phone number as the phone dials it.
class PhoneLink {
  PhoneLink._();

  static final RegExp _digits = RegExp(r'^\+?\d{5,15}$');

  /// `+90 (532) 000 00 00` -> `+905320000000`. Numbers are stored as E.164; an
  /// old national one is dialled as it is. Null = not a number (an extension
  /// in words, an e-mail address), so no button is offered for it.
  static String? dialable(String? stored) {
    var s = (stored ?? '').replaceAll(RegExp(r'[\s().\-/]'), '');
    if (s.startsWith('00')) s = '+${s.substring(2)}';
    return _digits.hasMatch(s) ? s : null;
  }
}

/// A place in the map app of the phone.
class MapLink {
  MapLink._();

  /// The point when it is known, else [query] (an address). Null = neither.
  static Uri? to({
    double? latitude,
    double? longitude,
    String? query,
    String? label,
    TargetPlatform? platform,
  }) {
    final point = latitude != null && longitude != null
        ? '$latitude,$longitude'
        : null;
    final words = (query ?? '').trim();
    if (point == null && words.isEmpty) return null;
    if ((platform ?? defaultTargetPlatform) == TargetPlatform.iOS) {
      final name = (label ?? '').trim();
      return Uri.https('maps.apple.com', '/', {
        if (point != null) 'll': point,
        'q': point == null || name.isEmpty ? point ?? words : name,
      });
    }
    // Opens the map app the person has chosen, not a browser.
    return Uri(
        scheme: 'geo',
        path: point ?? '0,0',
        query: 'q=${Uri.encodeQueryComponent(point ?? words)}');
  }
}
