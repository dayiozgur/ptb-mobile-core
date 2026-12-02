import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/di/service_locator.dart';
import '../../core/navigation/in_app_route.dart';
import '../../core/security/pinning/certificate_pin_guard.dart';
import '../../core/security/pinning/pinned_http_client.dart';
import 'dyn_w3_model.dart';

/// Why a code could not be drawn (maps to `widgets.qr_code.error.<suffix>`).
enum DynBarcodeError { unavailable, session, rejected, busy, failed }

/// Result of one render: an SVG document, or the reason it is missing.
class DynBarcodeResult {
  final String? svg;
  final DynBarcodeError? error;
  const DynBarcodeResult.ok(String this.svg) : error = null;
  const DynBarcodeResult.fail(DynBarcodeError this.error) : svg = null;
}

/// Client of the in-cluster barcode-renderer (`/_svc/barcode`), same protocol as
/// the web `PtbBarcodeServiceClient`: `GET /v1/capabilities` probe, then
/// `POST /v1/render` with `{symbology:'QR', content:'TEXT', data, format:'svg'}`
/// and the user's Supabase access token as Bearer. On mobile there is no same
/// origin, so the base is the app's web origin (`https://app.<code>.protoolbag.com`).
class DynBarcodeClient {
  DynBarcodeClient._();

  /// Test seam: replaces the whole render (text → result).
  static Future<DynBarcodeResult> Function(String text)? override;

  static http.Client? _client;
  static Future<bool>? _probe;
  static String? _probedBase;

  /// Forget the cached probe (tests, sign-in change).
  static void reset() {
    _probe = null;
    _probedBase = null;
    _client = null;
  }

  static http.Client get _http {
    if (_client != null) {
      return _client!;
    }
    return _client = sl.isRegistered<CertificatePinGuard>()
        ? PinnedHttpClient(sl<CertificatePinGuard>())
        : http.Client();
  }

  static String? get _base {
    final origin = InAppRoute.webOrigin;
    return origin == null ? null : '$origin/_svc/barcode';
  }

  static String? _token() {
    try {
      return sl<SupabaseClient>().auth.currentSession?.accessToken;
    } catch (_) {
      return null;
    }
  }

  /// True when the service answers capabilities with JSON that offers QR and a
  /// plain-text QR (service >= 1.2.0). A host without the route answers with
  /// the SPA's HTML, which counts as unavailable. Cached per base.
  static Future<bool> _available(String base) {
    if (_probe == null || _probedBase != base) {
      _probedBase = base;
      _probe = _doProbe(base);
    }
    return _probe!;
  }

  static Future<bool> _doProbe(String base) async {
    try {
      final res = await _http.get(Uri.parse('$base/v1/capabilities'),
          headers: const {
            'Accept': 'application/json'
          }).timeout(const Duration(seconds: 5));
      final type = res.headers['content-type'] ?? '';
      if (res.statusCode != 200 || !type.contains('application/json')) {
        return false;
      }
      final caps = jsonDecode(res.body);
      if (caps is! Map ||
          caps['service'] != 'barcode-renderer' ||
          caps['symbologies'] is! List ||
          !(caps['symbologies'] as List).contains('QR')) {
        return false;
      }
      final combos = caps['combinations'];
      if (combos is Map && combos['QR'] is Map) {
        return (combos['QR'] as Map)['TEXT'] is String;
      }
      return false; // no map: only the GS1 contents are drawn
    } catch (_) {
      return false;
    }
  }

  /// One plain-text QR code as SVG.
  static Future<DynBarcodeResult> renderQr(String text) async {
    final custom = override;
    if (custom != null) {
      return custom(text);
    }
    final base = _base;
    if (base == null) {
      return const DynBarcodeResult.fail(DynBarcodeError.unavailable);
    }
    if (text.length > dynQrMaxLength) {
      return const DynBarcodeResult.fail(DynBarcodeError.rejected);
    }
    if (!await _available(base)) {
      _probe = null; // a transient failure must not stick for the whole session
      return const DynBarcodeResult.fail(DynBarcodeError.unavailable);
    }
    final token = _token();
    if (token == null || token.isEmpty) {
      return const DynBarcodeResult.fail(DynBarcodeError.session);
    }
    try {
      final res = await _http
          .post(
            Uri.parse('$base/v1/render'),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'image/svg+xml, image/png',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'symbology': 'QR',
              'content': 'TEXT',
              'data': text,
              'format': 'svg',
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        return DynBarcodeResult.fail(_errorFor(res.statusCode));
      }
      final type = (res.headers['content-type'] ?? '').split(';').first.trim();
      if (res.headers['x-barcode-symbology'] != 'QR' ||
          type != 'image/svg+xml') {
        return const DynBarcodeResult.fail(DynBarcodeError.failed);
      }
      return DynBarcodeResult.ok(utf8.decode(res.bodyBytes));
    } catch (_) {
      return const DynBarcodeResult.fail(DynBarcodeError.failed);
    }
  }

  static DynBarcodeError _errorFor(int status) {
    if (status == 401) {
      return DynBarcodeError.session;
    }
    if (status == 422 || status == 413) {
      return DynBarcodeError.rejected;
    }
    if (status == 429 || status == 503 || status == 504) {
      return DynBarcodeError.busy;
    }
    return DynBarcodeError.failed;
  }
}
