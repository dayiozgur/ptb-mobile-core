import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;

import 'certificate_pin_guard.dart';

/// `http.Client` wrapper that consults a [CertificatePinGuard] before each request.
/// Passed to `Supabase.initialize(httpClient: ...)`; it covers REST, Auth, Storage and
/// Functions calls (supabase_flutter's realtime WebSocket uses dart:io directly and is not
/// covered, see docs/security/CERT-PINNING.md).
class PinnedHttpClient extends http.BaseClient {
  final http.Client _inner;
  final CertificatePinGuard _guard;

  PinnedHttpClient(this._guard, [http.Client? inner]) : _inner = inner ?? http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await _guard.guardRequest(request.url.host);
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

/// Dio counterpart of [PinnedHttpClient] (the core ApiClient).
class CertificatePinInterceptor extends Interceptor {
  final CertificatePinGuard guard;
  CertificatePinInterceptor(this.guard);

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    try {
      await guard.guardRequest(options.uri.host);
      handler.next(options);
    } on CertificatePinException catch (e) {
      handler.reject(
        DioException(requestOptions: options, error: e, type: DioExceptionType.badCertificate),
      );
    }
  }
}
