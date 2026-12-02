# Device integrity and attestation (MASVS-RESILIENCE) - design note

Status 2026-12-02. **Part 1 is implemented; part 2 is a design only, no code.**

## 1. Implemented: advisory root / jailbreak signal

`DeviceIntegrity` (`lib/src/core/security/device_integrity.dart`) + native heuristics in the core
plugin (`protoolbag_core/security` channel, `rootChecks`).

* Android checks: `Build.TAGS` contains `test-keys`; `su` binary in the usual paths; root
  management files (Magisk / SuperSU artefacts); `/system` mounted read-write.
* iOS checks (never on the simulator): jailbreak files (Cydia, Sileo, `/var/jb`, sshd, apt...);
  a write outside the sandbox succeeds.
* On a positive result: **one** dismissible warning banner per session (`DeviceIntegrityBanner`,
  rendered inside `BiometricLockGate`, so all six apps get it; text `security.integrity.warning`
  in tr / en / de, English fallback) and **one** event through `ErrorReportingService`
  (`device_integrity_compromised`, meta: platform + the names of the checks that fired; no device
  id, no paths, no user data in the payload).
* It **never blocks** the app. These checks are easy to bypass (Magisk DenyList, Frida) and a false
  positive must not lock a user out of payroll data.
* Why no package: the maintained candidates were `safe_device` (MIT; its Android manifest adds
  `ACCESS_FINE_LOCATION` / `ACCESS_COARSE_LOCATION` to every app, a privacy regression),
  `jailbreak_root_detection` (no licence declared on pub.dev, fails the licence gate),
  `flutter_jailbreak_detection` (BSD-3, last release 2023) and `root_jailbreak_sniffer`
  (Apache-2.0, ships a CMake native build and an isolated app-zygote service). The heuristics
  above are about 60 lines per platform and add no dependency or permission. The licence gate
  (`tool/ci/licenses.dart`) is untouched because no package was added for this.

A heuristic signal tells you "probably tampered"; it cannot tell you "genuine". Part 2 is the
control that can.

## 2. Design only: server-verified attestation

Goal: the backend can ask "is this request from the genuine, unmodified app on a genuine device?"
and decide per action (login, payroll read, sensitive writes) with a policy, not a client check.

### Components

1. **Client token** (mobile apps):
   * Android: **Play Integrity API** (standard request). The app asks Google Play for an
     integrity token bound to a server nonce (`requestHash` = SHA-256 of the action, e.g.
     `login:<nonce>`).
   * iOS: **App Attest** (`DCAppAttestService`): key generation + attestation once per install,
     then an assertion per request (counter-based). Fallback `DeviceCheck` is not used.
   * One Dart interface `AttestationProvider.token(action, nonce)` with two native
     implementations in the core plugin; apps never see tokens.
2. **Edge Function `verify-attestation`** (Supabase, `verify_jwt = true`, so the caller is a
   signed-in user):
   * `POST /nonce {action}` -> random 32-byte nonce, stored in `attestation_nonces`
     (`user_id`, `action`, `expires_at` = +2 min, single use).
   * `POST /verify {platform, action, nonce, token}`:
     * Android: call `playintegrity.googleapis.com/v1/<package>:decodeIntegrityToken` with a
       service account stored as an EF secret (**Google Cloud project, API enabled and linked in
       Play Console**: owner step). Check: nonce matches and is unused, `packageName` /
       `certificateSha256Digest` equal the Play App Signing certificate, `appRecognitionVerdict`
       is `PLAY_RECOGNIZED`, `deviceRecognitionVerdict` contains `MEETS_DEVICE_INTEGRITY`,
       token age < 2 min.
     * iOS: verify the attestation object per Apple's docs (certificate chain to the Apple App
       Attest root, nonce / `rpIdHash` = SHA-256 of the app id `<teamId>.<bundleId>`, counter,
       `aaguid` = production), store the public key per user+device in `attested_devices`;
       for assertions verify the signature against that key and require a strictly increasing
       counter.
   * Result: row in `attestation_results` (user, platform, verdict summary, expiry) and a short
     lived server-side "attested until" claim; **no raw tokens and no device identifiers are
     persisted beyond the App Attest key id**.
3. **Policy**: RLS / RPC checks read the claim for sensitive actions (payroll, exports). Phased:
   *observe* (log verdicts only) -> *warn* (UI hint) -> *enforce* for chosen actions. Start with
   observe for one release; a verdict outage (Google / Apple API down) **fails open** to the
   previous verdict for 24 h, never locks users out.
4. **Privacy**: attestation sends no personal data; the legal text for stores
   (Data safety / privacy labels) must mention "device integrity verdict".

### Rollout checklist (owner)

* Google Cloud project + Play Integrity API linked to each app in Play Console; service account
  secret in Supabase EF secrets.
* Apple: App Attest capability on each App ID (entitlement `com.apple.developer.devicecheck.appattest-environment`),
  `development` vs `production` environment per build.
* Decide the enforcement list (which actions) with the data owners; payroll in PHR first.
* Budget: Play Integrity standard requests have a daily quota (default 10 000 / day / project, can
  be raised); cache the verdict per session rather than per request.

### Explicitly out of scope here

No client or Edge Function code, no migration, no store configuration was added for part 2.
