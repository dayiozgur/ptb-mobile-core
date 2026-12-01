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
| Android backup | Gap | `android:allowBackup` is not set in `example_phr` manifest (default `true`): app data can be backed up via adb / cloud backup. Secure-storage keys are device-bound, but Hive files and prefs are backed up. Set `allowBackup="false"` or explicit `dataExtractionRules`. |
| No sensitive data in logs | Partial | Lint `avoid_print` is on; semgrep warns on printing credential-named values. A log review of the logger (`utils/logger.dart`) was not done. |
| App-switcher / screenshot protection | Gap | No `FLAG_SECURE` / iOS snapshot blur found. Biometric lock gate hides content only while locked. |
| `.env` bundled as an asset | Partial | The example apps ship `.env` as a Flutter asset (`example_phr/pubspec.yaml`), readable from the APK/IPA. It must contain only public client config (Supabase URL, publishable key); `supabase_client_key.dart` documents that the legacy anon/service_role JWT keys are disabled. Never put a service key there. |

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
| Certificate pinning | Gap | No pinning found (no `SecurityContext`, no pinning package, no `pin-set` in the network security config). Decision needed: Supabase/Cloudflare rotate certs, so pin the public key with a backup pin or accept the risk. |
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
| Release obfuscation | Partial | `scripts/build-release-android.sh` and `scripts/build-testflight.sh` use `--obfuscate --split-debug-info`; a manual `flutter build` without the flags is not obfuscated and CI build checks are debug builds. No R8 `minifyEnabled` / ProGuard rules are set in the app `build.gradle.kts` (Flutter's default release shrinking applies). |
| Release signing | Gap | `example_phr/android/app/build.gradle.kts` signs release with the **debug key** (template TODO). A real upload/app-signing key flow is required before Play distribution; the key must never enter the repo. |
| Root / jailbreak detection | Gap | None found (no detection plugin or native check). Decide whether this is a requirement (it is optional in MASVS-RESILIENCE and easily bypassed). |
| Anti-debug / tamper / integrity attestation | Gap | No Play Integrity / App Attest usage found. |
| Symbols handled safely | Met | Debug symbols are split out to `build/debug-info/...` (not shipped). |

## MASVS-PRIVACY

| Item | Status | Evidence / note |
|---|---|---|
| Data minimisation / purpose of permissions | Partial | Location foreground-only for PDKS geofence; permission strings exist. No privacy review of collected fields done. |
| Privacy policy / store labels | Unknown | Store listing prep exists (`docs/store`) but privacy labels / Data safety form status was not checked. |
| Erasure / consent flows | Unknown | KVKK / consent gates are implemented on the platform side (see the platform repo); the mobile flows were not reviewed here. |
| Crash/error reporting content | Partial | `error_reporting_service.dart` sends events to the platform's `error_events` table; the payload content (PII) was not reviewed. |

## Open decisions for the owner

1. Certificate pinning: yes/no, and the rotation plan.
2. `allowBackup="false"` (or data-extraction rules) for all apps.
3. Release signing (Play upload key, Apple distribution) and obfuscated-release build in CI.
4. Root/jailbreak and integrity attestation: required for any product (e.g. payroll data in PHR)?
5. `FLAG_SECURE` / snapshot blur for screens with payroll or personal data.
