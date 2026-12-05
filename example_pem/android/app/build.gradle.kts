import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---- Firebase / FCM (Android push) -------------------------------------------------------------
// The google-services plugin is applied ONLY when the app has a google-services.json (app dir or
// a flavor dir src/<flavor>/). Without it the app still builds and runs; Android push is then
// skipped at runtime (FcmRegistrar logs and returns). Where to put the file: docs/push/ANDROID-FCM.md
val ptbAppDir: File = project.projectDir
val ptbHasGoogleServices: Boolean =
    File(ptbAppDir, "google-services.json").isFile ||
        (File(ptbAppDir, "src").listFiles()?.any { File(it, "google-services.json").isFile } ?: false)
if (ptbHasGoogleServices) {
    apply(plugin = "com.google.gms.google-services")
}

// ---- Release signing (docs/security/RELEASE-SIGNING.md) -------------------------------------
// The upload key is read from a key.properties file that never enters the repo. Path: env
// PTB_ANDROID_KEY_PROPERTIES, default `android/key.properties` (relative to the app directory).
// Debug builds (and CI, which builds debug/unsigned) do not need it; a RELEASE build without
// it fails with a clear message instead of silently falling back to the debug key.
val ptbKeyPropsPath: String = System.getenv("PTB_ANDROID_KEY_PROPERTIES") ?: "android/key.properties"
val ptbKeyPropsFile: File = File(ptbKeyPropsPath).let {
    if (it.isAbsolute) it else File(rootProject.projectDir.parentFile, ptbKeyPropsPath)
}
val ptbKeyProps = Properties().apply {
    if (ptbKeyPropsFile.isFile) ptbKeyPropsFile.inputStream().use { load(it) }
}
val ptbMissingKeyProps: List<String> = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    .filter { ptbKeyProps.getProperty(it).isNullOrBlank() }
val ptbReleaseSigningReady: Boolean = ptbKeyPropsFile.isFile && ptbMissingKeyProps.isEmpty()

gradle.taskGraph.whenReady {
    val releaseRequested = allTasks.any { t ->
        t.project == project && t.name in setOf("assembleRelease", "bundleRelease", "packageRelease")
    }
    if (releaseRequested && !ptbReleaseSigningReady) {
        throw GradleException(
            "Release signing is not configured: " +
                (if (!ptbKeyPropsFile.isFile) "key.properties not found at '${ptbKeyPropsFile.path}'"
                else "key.properties is missing the entries ${ptbMissingKeyProps.joinToString()}") +
                ". Release builds are never signed with the debug key. Create the Play upload key " +
                "and key.properties as described in docs/security/RELEASE-SIGNING.md " +
                "(set PTB_ANDROID_KEY_PROPERTIES to use another path), or build with --debug."
        )
    }
}

android {
    namespace = "com.protoolbag.protoolbag_pem"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications (çekirdek), java.time API'lerini eski
        // Android'lerde kullanabilmek için core library desugaring gerektiriyor.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.protoolbag.protoolbag_pem"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    if (ptbReleaseSigningReady) {
        signingConfigs {
            create("release") {
                val sf = File(ptbKeyProps.getProperty("storeFile"))
                storeFile = if (sf.isAbsolute) sf else File(ptbKeyPropsFile.parentFile, sf.path)
                storePassword = ptbKeyProps.getProperty("storePassword")
                keyAlias = ptbKeyProps.getProperty("keyAlias")
                keyPassword = ptbKeyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // No debug-key fallback: unsigned unless key.properties is present (and then the
            // taskGraph check above has already let a signed build through).
            if (ptbReleaseSigningReady) signingConfig = signingConfigs.getByName("release")
            // R8 (code shrinking + obfuscation) and resource shrinking. Keep rules for the
            // Flutter plugins are in proguard-rules.pro. Not verified on a device.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // core library desugaring runtime (isCoreLibraryDesugaringEnabled ile eşleşir)
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
