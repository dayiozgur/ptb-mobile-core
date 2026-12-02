# Release signing and shrinking (MASVS-RESILIENCE)

Status 2026-12-02. Applies to the six apps (`example_pms|phr|crm|ppm|fixflow|pem`) and the demo
`example/`.

## Android

* **No debug-key signing of release builds any more.** Each `android/app/build.gradle.kts` reads
  the upload-key settings from a `key.properties` file whose path is the environment variable
  `PTB_ANDROID_KEY_PROPERTIES`, default `android/key.properties` (relative to the app directory,
  e.g. `example_phr/android/key.properties`).
* Required entries: `storeFile` (absolute, or relative to the `key.properties` file),
  `storePassword`, `keyAlias`, `keyPassword`.
* **A release build without a complete `key.properties` fails** before any task runs:

  ```
  Release signing is not configured: key.properties not found at '<app>/android/key.properties'.
  Release builds are never signed with the debug key. Create the Play upload key and
  key.properties as described in docs/security/RELEASE-SIGNING.md (set
  PTB_ANDROID_KEY_PROPERTIES to use another path), or build with --debug.
  ```

  (Checked with `flutter build apk --release` in `example_phr` without the file.) Debug builds
  and CI (debug / unsigned build checks, MobSF debug APK) are unaffected.
* `.gitignore` covers `**/key.properties`, `*.jks`, `*.keystore`. Keys, passwords and
  `key.properties` never enter the repo, a CI secret or a log; the build script prints only the
  file path and the names of missing entries, never values.
* **R8 / resource shrinking** is on for release (`isMinifyEnabled = true`,
  `isShrinkResources = true`) with `app/proguard-rules.pro` (keeps for the core plugin,
  flutter_secure_storage / Tink, local_auth, image_cropper; `-dontwarn` for the optional ML Kit
  script modules and Play Core). The R8 step itself was run for `example_phr`
  (`gradlew :app:minifyReleaseWithR8` succeeded). **R8 was NOT verified on a device**: smoke-test
  a signed release build (login, biometric unlock, secure storage round trip, QR/OCR scan, image
  crop, push notification) on a real Android device before the first upload; a missing keep rule
  shows up as a crash or a `ClassNotFoundException` in exactly those flows.
* Dart obfuscation stays in `scripts/build-release-android.sh`
  (`--obfuscate --split-debug-info`); build releases with that script.

### Owner steps (Play)

1. Create the **upload key** on a trusted machine (never in the repo or CI):
   `keytool -genkeypair -v -storetype PKCS12 -keystore <path>/ptb-upload.jks -alias upload
   -keyalg RSA -keysize 4096 -validity 9125` and note the passwords in the team password
   manager. One upload key for all apps is acceptable; one per app limits blast radius (PM
   decision).
2. Create `<app>/android/key.properties` (or point `PTB_ANDROID_KEY_PROPERTIES` at a file outside
   the checkout) with the four entries above.
3. In Play Console enrol each app in **Play App Signing** (Google holds the app-signing key; you
   keep only the upload key). Back up the upload keystore and passwords; a lost upload key can be
   reset through Play support, a lost app-signing key cannot exist under Play App Signing.
4. Build with `scripts/build-release-android.sh` and upload the `.aab`.
5. Run MobSF on a **release** artifact once and make the `mobsf` job blocking
   (see MOBILE-SECURITY-CI.md).

## iOS

Apple distribution uses the existing script `scripts/build-testflight.sh` (obfuscated build,
signing identity and provisioning from the owner's Keychain / App Store Connect API key, not
from the repo). Nothing in this change touches iOS signing. Keys (`.p8`, certificates, profiles)
stay out of the repo (`*.p8`, `.secrets/` are already ignored) and out of CI logs.
