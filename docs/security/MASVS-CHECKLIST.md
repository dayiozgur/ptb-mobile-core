# OWASP MASVS v2 checklist

Status as of 2026-12-02, from reading the code in this repo (core `lib/` + `example_phr`
native config as the representative app; the other apps' manifests were only spot-checked for
`usesCleartextTraffic`). This is a **self-assessment from static reading**, not a test report:
nothing here was verified on a device or by a penetration test. Status values: **Met** (code
evidence), **Partial**, **Gap**, **Unknown** (not checked / needs a runtime or owner answer).

## MASVS-STORAGE

| Item | Status | Evidence / note |
|---|---|---|
| Secrets and tokens in secure storage | Met | `lib/src/core/storage/secure_storage.dart`: `flutter_secure_storage` with Android `encryptedSharedPreferences`, iOS Keychain `first_unlock_this_device` (not synced to iCloud). Supabase session via `supabase_secure_local_storage.dart`. |
| Local cache / offline queue encrypted | Met | `hive_encryption.dart`: Hive boxes AES-256, key held in secure storage; migration path for old plaintext boxes. |
| Credentials not written to SharedPreferences | Met (rule-checked) | Semgrep rule `ptb-mobile-dart-sensitive-in-shared-preferences` is blocking in CI; 0 findings. Other SharedPreferences use is not audited. |
| Android backup | Met (2026-12-02, static) | All seven Android manifests: `android:allowBackup="false"`, `android:fullBackupContent="false"`, `android:dataExtractionRules="@xml/data_extraction_rules"` (res/xml in every app excludes every domain for cloud backup and device transfer). Not verified with `adb backup` on a device. |
| No sensitive data in logs | Partial | Lint `avoid_print` is on; semgrep warns on printing credential-named values. A log review of the logger (`utils/logger.dart`) was not done. |
| App-switcher / screenshot protection | Met (code), not device-verified | Core `SecureScreen` / `SecureScreenGuard` (`lib/src/core/security/secure_screen.dart`): Android `FLAG_SECURE` (reference counted), iOS blur overlay when the app goes inactive, installed for **all** apps by `CoreInitializer` (iOS) . PHR: whole app protected (`example_phr/lib/app.dart`). Other apps: core login screen, accept-invite (password set), security screen and the change-password sheet, and any dashboard that shows the net-salary tile (`PayslipNetTile`). No payroll screens exist outside PHR (grep). iOS cannot block screenshots without private API; the blur is the control. Unit tested with a fake backend. |
| `.env` bundled as an asset | Met (gated) | `tool/ci/env-asset-check.sh` (job `envassets` in `mobile-security.yml`): every app's `.env` / `.env.example` (and other `.env*` assets) may hold only the allow-listed public keys (`SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_ANON_KEY`, `API_BASE_URL`, `APP_NAME`, `DEBUG_MODE`); secret-looking names (SERVICE_ROLE, SECRET, PASSWORD, PRIVATE, TOKEN, JWT) and secret-shaped values fail; values are never printed. CI runs it on a placeholder `.env`. The real `.env` is checked only when the script runs locally on a machine that has it. |

## MASVS-CRYPTO

| Item | Status | Evidence / note |
|---|---|---|
| Platform-provided key storage | Met | Keychain / Android Keystore through `flutter_secure_storage`; Hive key from `Hive.generateSecureKey` (CSPRNG). |
| No hard-coded keys | Met (scanned) | gitleaks full history (406 commits on 2026-12-02) and semgrep `p/secrets`: no findings. |
| Custom crypto | Unknown | No dedicated crypto library in `pubspec.yaml`; app-level hashing/encryption beyond the above was not audited. |

## MASVS-AUTH

| Item | Status | Evidence / note |
|---|---|---|
| Server-side authentication (Supabase Auth) | Met | `lib/src/core/auth/auth_service.dart`; authorisation is enforced server-side (RLS), covered by the platform repo. |
| Biometric re-authentication | Met | `local_auth` + `BiometricAuth`; `BiometricLockGate` locks on app start and after backgrounding (user opt-in in Settings). Not bound to a Keystore/Keychain key (UI-level gate, "weak" biometric binding). |
| Session expiry / refresh handling | Unknown | Delegated to supabase_flutter; token lifetime is a backend setting. |
| Step-up auth for sensitive actions | Unknown | Not reviewed. |

## MASVS-NETWORK

| Item | Status | Evidence / note |
|---|---|---|
| TLS only, cleartext off in release | Met | Android: `usesCleartextTraffic="false"` in all six apps; main `network_security_config.xml` base-config `cleartextTrafficPermitted="false"`; debug override allows only localhost / 127.0.0.1 / 10.0.2.2. iOS: `NSAllowsArbitraryLoads=false` (also for web content). Semgrep rules fail the build if this regresses. |
| Only system CAs trusted | Met | `<certificates src="system"/>`, no user CAs. |
| Certificate pinning | Partial: implemented, **report-only** (2026-12-02) | CA-level SPKI SHA-256 pins (intermediates + roots + same-family backups) for `*.supabase.co` and `*.protoolbag.com`, expiring 2027-12-01 (fail-open after). Dart: `CertificatePinGuard` + native chain probe, wired into Supabase (`httpClient:`) and the Dio `ApiClient`; mismatch = one no-PII event, connection continues. Android `network_security_config.xml` carries the same pin-set with `expiration`. Enforcement planned for the next release. Pins, sources and rotation runbook: `docs/security/CERT-PINNING.md`. Unit tested (match, mismatch in both modes, expiry, fail-open); no device run. Gaps: realtime WebSocket and tile/image downloads are outside the Dart guard. |
| TLS validation never disabled | Met | Semgrep rule `ptb-mobile-dart-bad-certificate-callback` (blocking), 0 findings. |

## MASVS-PLATFORM

| Item | Status | Evidence / note |
|---|---|---|
| Minimal permissions | Met | PHR declares INTERNET, coarse/fine location (foreground only, no background location); iOS usage descriptions present (camera, Face ID, location when-in-use, photos). Other apps not diffed. |
| Deep links | Partial | Custom schemes only (`ptbphr://oauth-callback`, server allow-list `MOBILE_SCHEMES`). Custom schemes can be claimed by another app; there is no verified App Link / Universal Link. Keep the OAuth flow PKCE / state-checked server side (not verified here). |
| Exported components | Partial | `MainActivity` exported (launcher + deep link, required). Other components come from plugins; not enumerated. |
| WebView hardening | Unknown | WebView usage not audited. |
| Clipboard / keyboard cache of secrets | Unknown | Not reviewed (`obscureText` password fields use `AppPasswordField`). |

## MASVS-CODE

| Item | Status | Evidence / note |
|---|---|---|
| Dependencies scanned | Met | `mobile-security.yml` `deps` job (osv-scanner, CRITICAL/HIGH block) over all lock files; 0 known vulnerabilities on 2026-12-02. |
| Licences controlled | Met | `licenses` job; no GPL/AGPL/SSPL dependency (240 hosted packages; MPL-2.0 for the Linux-only geolocator transitives). |
| SBOM | Met | CycloneDX per app, artifacts. |
| Static analysis | Met | `flutter analyze` (0 warnings, ratcheted), semgrep, MobSF (non-blocking). |
| Input validation | Unknown | Not audited; backend validates (RLS / Edge Functions). |
| Up-to-date SDK / targetSdk | Partial | Flutter 3.47.5 pinned stable; `targetSdk = flutter.targetSdkVersion` follows Flutter's default. |

## MASVS-RESILIENCE

| Item | Status | Evidence / note |
|---|---|---|
| Release obfuscation | Partial (R8 build-verified, not device-verified) | `scripts/build-release-android.sh` and `scripts/build-testflight.sh` use `--obfuscate --split-debug-info`; a manual `flutter build` without the flags is not obfuscated and CI build checks are debug builds. R8 is now on for release in all seven apps (`isMinifyEnabled`, `isShrinkResources`, `proguard-rules.pro`); `minifyReleaseWithR8` ran successfully for `example_phr`; a signed release build was never run on a device. |
| Release signing | Met in code; keys are an owner step | Debug-key signing removed. Release reads `key.properties` (`PTB_ANDROID_KEY_PROPERTIES`, default `android/key.properties`) and **fails with a clear message when it is missing** (verified for `example_phr`). `key.properties`, `*.jks`, `*.keystore` are gitignored. The Play upload key / Play App Signing enrolment does not exist yet: `docs/security/RELEASE-SIGNING.md`. |
| Root / jailbreak detection | Met (advisory) | `DeviceIntegrity` + native heuristics in the core plugin; one dismissible warning banner per session (tr/en/de) and one no-PII event (platform + check names); **never blocks**. Easily bypassed by design; the real control is attestation below. |
| Anti-debug / tamper / integrity attestation | Gap (designed) | Design only: `docs/security/INTEGRITY-ATTESTATION-DESIGN.md` (Play Integrity / App Attest, verified in a Supabase Edge Function). No code. |
| Symbols handled safely | Met | Debug symbols are split out to `build/debug-info/...` (not shipped). |

## MASVS-PRIVACY

| Item | Status | Evidence / note |
|---|---|---|
| Data minimisation / purpose of permissions | Partial | Location foreground-only for PDKS geofence; permission strings exist. No privacy review of collected fields done. |
| Privacy policy / store labels | Unknown | Store listing prep exists (`docs/store`) but privacy labels / Data safety form status was not checked. |
| Erasure / consent flows | Unknown | KVKK / consent gates are implemented on the platform side (see the platform repo); the mobile flows were not reviewed here. |
| Crash/error reporting content | Partial | `error_reporting_service.dart` sends events to the platform's `error_events` table; the payload content (PII) was not reviewed. |

## Decisions (PM, 2026-12-02) and what is still open

Decided and implemented in this change (M1 store-release prerequisites):

1. Certificate pinning: yes, CA-level SPKI, 12-month expiry, fail-open, report-only now,
   enforce in the next release (`CERT-PINNING.md`).
2. `allowBackup="false"` + `fullBackupContent="false"` + `dataExtractionRules` in all apps.
3. Release signing from `key.properties`, R8 on (`RELEASE-SIGNING.md`).
4. Root/jailbreak: advisory banner + event, never blocks; attestation designed, not built.
5. Screenshot / app-switcher protection: PHR whole app, login / password / payroll elsewhere,
   iOS blur everywhere.
6. `.env` asset gate in CI.

Still open for the owner:

* Create the Play upload key and enrol in Play App Signing; configure iOS distribution secrets.
* Flip pinning to `enforce` after one release of clean `cert_pin_mismatch` data; add the
  quarterly pin check and the 2027-12-01 expiry to the release checklist.
* Build the attestation (Google Cloud / Play Integrity setup, App Attest entitlement) and decide
  which actions to enforce on.
* Run all of this on real devices (R8 smoke test, FLAG_SECURE, iOS blur, root banner on a rooted
  device, `adb backup`, a pin mismatch through a proxy): nothing above was device-verified.
* Add the new `security.integrity.*` keywords to the platform `keywords` table if the DB layer
  should own the texts (static tr/en/de fallbacks ship in the app).
