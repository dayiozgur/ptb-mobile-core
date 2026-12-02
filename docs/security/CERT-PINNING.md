# Certificate pinning (MASVS-NETWORK)

Status 2026-12-02: implemented, **report-only**. Enforcement is planned for the release after
the first store release. Nothing here was verified on a device; the Dart logic is unit tested
(`test/core/security/pinning_test.dart`), the Swift file type-checks against the iOS SDK, the
Android Java compiles in the `example_phr` debug build.

## Decisions (PM, final)

* Pin **CA-level SubjectPublicKeyInfo SHA-256** hashes (intermediates and roots, plus backups of
  the same CA family), never leaf certificates, so a normal certificate renewal never trips a pin.
* Hosts: `*.supabase.co` (the Supabase project host) and `*.protoolbag.com`.
* Pins expire: `kPinsExpireAt` = **2027-12-01** (about 12 months after 2026-12-02). After that
  date pinning is OFF (fail-open) in Dart and in the Android config, so an app that is never
  updated cannot be bricked by a CA change.
* Mode switch `PinningMode.reportOnly | enforce` (`pin_policy.dart`, `kDefaultPinPolicy`).
  Shipped: **reportOnly**. A mismatch sends one no-PII `warn` event through
  `ErrorReportingService` (message `cert_pin_mismatch`; meta: pinned host, mode, 8-char prefixes
  of the observed public SPKI hashes, platform) and the connection continues. Like every client
  error event it is attributed to the signed-in session by `log-client-error`; events raised
  before sign-in stay in the (capped) buffer until a session exists.

## How it works

Dart's `HttpClient` / `SecureSocket` only expose the **leaf** certificate (`peerCertificate`), not
the chain, and it ignores Android's `network_security_config`. CA-level SPKI pinning therefore
cannot be done in pure Dart. Packages were evaluated: `http_certificate_pinning` (Apache-2.0,
maintained) pins the SHA-256 of the **leaf certificate** only (Android takes
`serverCertificates[0]`, iOS the leaf), which breaks at every Let's Encrypt renewal (90 days), and
`ssl_pinning_plugin` is unmaintained (2021) and leaf-only too. Neither satisfies the decision, so
the core ships a small native probe:

1. `CertificatePinGuard` (Dart, `lib/src/core/security/pinning/`) decides per host. Hosts outside
   the rules are never touched.
2. For a pinned host it asks the native probe (`protoolbag_core/security` channel,
   `chainSpkiSha256`) for the SPKI SHA-256 of every certificate of the served chain. The probe is
   one TLS handshake (no HTTP request) validated against the platform trust store with host-name
   verification, so only trusted chains are compared.
   * Android: `ProtoolbagCorePlugin.java`, `PublicKey.getEncoded()` = SPKI DER.
   * iOS: `ios/Classes/ProtoolbagCorePlugin.swift`, Network.framework verify block + the
     standard ASN.1 headers for RSA 2048/3072/4096 and EC P-256/P-384.
3. Match = at least one chain element is in the host's pin set. Result cached 15 minutes
   (mismatch: 1 minute); concurrent callers share one probe.
4. `PinnedHttpClient` (`http.BaseClient`, passed as `Supabase.initialize(httpClient:)`) and
   `CertificatePinInterceptor` (Dio, core `ApiClient`) consult the guard before each request.
   Report-only: the probe runs in the background and never delays the request. Enforce: the
   request waits for the verdict and fails with `CertificatePinException` on mismatch.
5. A probe that cannot complete (offline, unsupported platform, test) **fails open**.

Known limits (document, do not hide):

* The probe is a separate connection from the request (like the package approach). It detects a
  MITM that serves a different chain, but is not bound to the very socket of the request.
* Not covered: supabase_flutter's realtime WebSocket (uses `dart:io` directly), image/map tile
  downloads, WebViews. They share the hosts, so the guard still sees the host on REST calls.
* The Android `network_security_config` pin-set below is **enforced by the platform stack**
  (Java `HttpsURLConnection`, WebView) from day one, independent of the Dart mode. In the apps the
  Java stack is used by the native probe only; a platform rejection is reported as a mismatch
  (`platform_pins_rejected: true`).
* Debug builds use `src/debug/res/xml/network_security_config.xml` (no pins, localhost
  cleartext) so local development is unaffected.

## The pin set (taken 2026-12-02, read-only `openssl s_client -showcerts`)

Observed chains: `gzdhnonhjnxjpqcnrohu.supabase.co`: `CN=supabase.co` ← **WE1** ←
**GTS Root R4** ← GlobalSign Root CA (cross-sign). `app.crm.protoolbag.com` (also checked
`app.pms`, `app.phr`, `admin.protoolbag.com`: same chain): `CN=server.protoolbag.com` ← Let's
Encrypt **YR1** ← **ISRG Root YR** ← ISRG Root X1 (cross-sign).

### `*.supabase.co` (Google Trust Services)

| Subject | SPKI SHA-256 (base64) | Role | Source |
|---|---|---|---|
| GTS WE1 (intermediate) | `kIdp6NNE…` | observed | served chain, cert #2 (valid to 2029-02-20) |
| GTS Root R4 | `mEflZT5e…` | observed root | served chain #3; macOS system root store |
| GTS Root R3 | `QXnt2YHv…` | backup, same family | macOS system root store (valid to 2036-06-22) |
| GTS Root R1 | `hxqRlPTu…` | backup | macOS system root store |
| GTS Root R2 | `Vfd95BwD…` | backup | macOS system root store |
| GlobalSign Root CA | `K87oWBWM…` | cross-signer of R4 | macOS system root store (valid to 2028-01-28) |

(The chain-position-2 intermediate WE1 is pinned; sibling intermediates WE2/WE3/WE4 chain to the
same roots and are covered by the root pins.)

### `*.protoolbag.com` (Let's Encrypt)

| Subject | SPKI SHA-256 (base64) | Role | Source |
|---|---|---|---|
| Let's Encrypt YR1 (intermediate) | `LoMHBott…` | observed | served chain #2 (valid to 2028-09-02) |
| ISRG Root YR | `fk6IOKit…` | observed root | served chain #3; https://letsencrypt.org/certs/gen-y/root-yr.pem |
| ISRG Root YE | `sCkq5UWX…` | backup, same family | https://letsencrypt.org/certs/gen-y/root-ye.pem |
| ISRG Root X1 | `C5+lpZ7t…` | cross-signer of YR | macOS system root store (valid to 2035-06-04) |
| ISRG Root X2 | `diGVwiVY…` | backup | macOS system root store |

The full 44-character values live in `lib/src/core/security/pinning/pin_policy.dart` and (as an
exact mirror, checked by a unit test) in every app's
`android/app/src/main/res/xml/network_security_config.xml`
(`example_pms|phr|crm|ppm|fixflow|pem`; the demo `example/` has no network security config).

Recompute any pin yourself:

```sh
echo | openssl s_client -connect HOST:443 -servername HOST -showcerts 2>/dev/null \
  | awk '/BEGIN CERT/{n++} {print > "cert" n ".pem"}'
openssl x509 -in cert2.pem -noout -pubkey | openssl pkey -pubin -outform der \
  | openssl dgst -sha256 -binary | openssl enc -base64
```

## Rotation runbook

1. **Quarterly and whenever a CA announces a change** (Google Trust Services / Let's Encrypt
   announcement lists, Supabase changelog): re-run the commands above for one host of each
   family and compare with the table. A new intermediate under an already-pinned root needs no
   change.
2. **New root or CA switch** (e.g. Supabase moves to another CA): add the new root and
   intermediate SPKIs to `kSupabasePins` / `kProtoolbagPins` AND to both `<pin-set>` blocks in the
   six `network_security_config.xml`, ship a release **before** the cut-over, keep the old pins for
   at least one full app-update cycle. The unit test fails if the Dart and XML sets diverge.
3. **Before enforcing**: watch the `cert_pin_mismatch` events (`error_events`, `context_ref =
   'security.pinning'`) for at least one release cycle. Zero mismatches from real devices, or
   every mismatch explained (corporate TLS-inspection proxies are the usual cause), then flip
   `mode: PinningMode.enforce` in `kDefaultPinPolicy` (or pass `pinPolicy:` to
   `CoreInitializer`/`setupServiceLocator`). Enforcement ships in a normal release.
4. **Expiry**: `kPinsExpireAt` (and `expiration=` in the XML) is 2027-12-01. Re-take the pins and
   push the date out by 12 months in every release; builds older than the date silently stop
   pinning. Put a reminder in the release checklist two months before the date.
5. **Emergency (a pinned CA key is compromised or a CA distrusted)**: remove its pin and ship
   an update; older installs fall back to platform trust only once the expiry passes, so keep the
   expiry short while the incident lasts. A server-driven kill switch is deliberately not built
   (it would be an unauthenticated downgrade path).
