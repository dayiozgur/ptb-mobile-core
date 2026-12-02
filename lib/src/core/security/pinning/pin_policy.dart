/// Certificate-pinning policy (MASVS-NETWORK). Pure Dart, no platform access.
///
/// What is pinned: the base64 SHA-256 of the SubjectPublicKeyInfo of **CA** certificates
/// (intermediates and roots, plus backups of the same CA family), never the leaf, so a normal
/// certificate renewal never trips it. Pin sources, subjects and the rotation runbook are in
/// `docs/security/CERT-PINNING.md`; the same set is mirrored in every app's
/// `network_security_config.xml`.
library;

/// `reportOnly`: a mismatch is reported (no PII) and the connection continues.
/// `enforce`: a mismatch blocks the request. Enforcement is planned for the release after
/// the first store release; see the doc.
enum PinningMode { reportOnly, enforce }

/// What the guard concluded for one host.
enum PinDecision {
  /// Host is not covered by any rule.
  notPinned,

  /// Pins are past their expiry date: pinning is OFF (fail-open).
  expired,

  /// At least one certificate of the served chain matches a pin.
  match,

  /// The chain was read and contains none of the pins.
  mismatch,

  /// The chain could not be read (offline, platform without the native probe, ...).
  /// Fail-open: the request itself will fail on its own if the network is really down.
  probeFailed,
}

/// Pins for one domain (and optionally all its subdomains).
class PinRule {
  final String domain;
  final bool includeSubdomains;

  /// Base64 SHA-256 SPKI hashes; a match on any one of them is enough.
  final Set<String> spkiSha256;

  const PinRule({
    required this.domain,
    this.includeSubdomains = true,
    required this.spkiSha256,
  });

  bool matches(String host) {
    final h = host.toLowerCase();
    final d = domain.toLowerCase();
    if (h == d) return true;
    return includeSubdomains && h.endsWith('.$d');
  }
}

class PinPolicy {
  final PinningMode mode;
  final List<PinRule> rules;

  /// After this instant pinning is off (so an app that is never updated cannot be bricked by
  /// a CA change). Compared in UTC.
  final DateTime expiresAt;

  const PinPolicy({
    required this.mode,
    required this.rules,
    required this.expiresAt,
  });

  PinPolicy copyWith({PinningMode? mode}) =>
      PinPolicy(mode: mode ?? this.mode, rules: rules, expiresAt: expiresAt);

  bool isExpired(DateTime now) => !now.toUtc().isBefore(expiresAt.toUtc());

  PinRule? ruleFor(String host) {
    for (final r in rules) {
      if (r.matches(host)) return r;
    }
    return null;
  }

  /// Pure decision: [chainSpkiSha256] is the chain as served (null = unreadable).
  PinDecision evaluate(String host, List<String>? chainSpkiSha256, DateTime now) {
    final rule = ruleFor(host);
    if (rule == null) return PinDecision.notPinned;
    if (isExpired(now)) return PinDecision.expired;
    if (chainSpkiSha256 == null || chainSpkiSha256.isEmpty) {
      return PinDecision.probeFailed;
    }
    return chainSpkiSha256.any(rule.spkiSha256.contains)
        ? PinDecision.match
        : PinDecision.mismatch;
  }
}

/// Pins expire about 12 months after they were taken (2026-12-02). Rotate before this date;
/// after it pinning is OFF.
final DateTime kPinsExpireAt = DateTime.utc(2027, 12, 1);

/// SPKI pins of `*.supabase.co` (Google Trust Services; observed chain WE1 -> GTS Root R4 ->
/// GlobalSign Root CA). Subjects and sources: docs/security/CERT-PINNING.md.
const Set<String> kSupabasePins = {
  'kIdp6NNEd8wsugYyyIYFsi1ylMCED3hZbSR8ZFsa/A4=', // WE1 (intermediate, observed)
  'mEflZT5enoR1FuXLgYYGqnVEoZvmf9c2bVBpiOjYQ0c=', // GTS Root R4 (observed)
  'QXnt2YHvdHR3tJYmQIr0Paosp6t/nggsEGD4QJZ3Q0g=', // GTS Root R3 (backup, same family)
  'hxqRlPTu1bMS/0DITB1SSu0vd4u/8l8TjPgfaAp63Gc=', // GTS Root R1 (backup)
  'Vfd95BwDeSQo+NUYxVEEIlvkOlWY2SalKK1lPhzOx78=', // GTS Root R2 (backup)
  'K87oWBWM9UZfyddvDfoxL+8lpNyoUB2ptGtn0fv6G2Q=', // GlobalSign Root CA (cross-signer of R4)
};

/// SPKI pins of `*.protoolbag.com` (Let's Encrypt; observed chain YR1 -> Root YR -> ISRG Root X1).
const Set<String> kProtoolbagPins = {
  'LoMHBotttiDko50Gi13uXW71eIy7LAttI+rYT8wXF4w=', // Let's Encrypt YR1 (intermediate, observed)
  'fk6IOKit1ild5647BH06ujSIq5XbCgqlbYl6ANhhi88=', // ISRG Root YR (observed)
  'sCkq5UWXjg+7mKu9lMhhYF5bGLsy7VI/UNW3tccdR7w=', // ISRG Root YE (backup, same family)
  'C5+lpZ7tcVwmwQIMcRtPbsQtWLABXhQzejna0wHFr8M=', // ISRG Root X1 (cross-signer of YR)
  'diGVwiVYbubAI3RW4hB9xU8e/CH2GnkuvVFZE8zmgzI=', // ISRG Root X2 (backup)
};

/// The shipped policy. Report-only now; flip [PinningMode.enforce] in the next release.
final PinPolicy kDefaultPinPolicy = PinPolicy(
  mode: PinningMode.reportOnly,
  expiresAt: kPinsExpireAt,
  rules: const [
    PinRule(domain: 'supabase.co', spkiSha256: kSupabasePins),
    PinRule(domain: 'protoolbag.com', spkiSha256: kProtoolbagPins),
  ],
);
