# R8 / ProGuard keep rules of the release build (MASVS-RESILIENCE; docs/security/RELEASE-SIGNING.md).
# Flutter's own rules and the consumer rules shipped by most plugin AARs are applied
# automatically; the entries below cover what is reflective / optional in the plugins used by
# protoolbag_core. NOT verified on a device: smoke-test a signed release build before shipping.

# Core native half (MethodChannel plugin, registered by name in GeneratedPluginRegistrant).
-keep class com.protoolbag.core.** { *; }

# flutter_secure_storage (EncryptedSharedPreferences / Keystore, reflective cipher lookup).
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class androidx.security.crypto.** { *; }
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
-dontwarn com.google.crypto.tink.**

# local_auth (BiometricPrompt via androidx.biometric).
-keep class io.flutter.plugins.localauth.** { *; }
-keep class androidx.biometric.** { *; }

# ML Kit text recognition: optional script modules are not bundled (only Latin).
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# image_cropper (uCrop) is also referenced by class name from the manifest.
-keep class com.yalantis.ucrop.** { *; }
-dontwarn com.yalantis.ucrop.**

# Flutter deferred components (Play Core is not used).
-dontwarn com.google.android.play.core.**
