import '../../di/service_locator.dart';
import '../../observability/error_reporting_service.dart';
import 'certificate_pin_guard.dart';
import 'pin_policy.dart';

/// Production guard: native chain probe + reporting through [ErrorReportingService]
/// (resolved lazily; it is registered after Supabase is initialised).
///
/// The event carries no personal data: level `warn`, a fixed message, the pinned host
/// (public), the pinning mode, 8-char prefixes of the observed public SPKI hashes and the
/// platform (added by the reporter). The reporting endpoint attributes the event to the
/// signed-in session server-side like any other client error.
CertificatePinGuard buildCertificatePinGuard({PinPolicy? policy}) {
  return CertificatePinGuard(
    policy: policy ?? kDefaultPinPolicy,
    chainProvider: NativeChainProbe.chain,
    reporter: _reportMismatch,
  );
}

void _reportMismatch(PinMismatchEvent e) {
  if (!sl.isRegistered<ErrorReportingService>()) return;
  sl<ErrorReportingService>().capture(
    'cert_pin_mismatch',
    level: 'warn',
    contextRef: 'security.pinning',
    extraMeta: {
      'kind': 'cert_pin_mismatch',
      'host': e.host,
      'mode': e.mode.name,
      'observed': e.observedPrefixes,
      'platform_pins_rejected': e.platformRejected,
    },
  );
}
