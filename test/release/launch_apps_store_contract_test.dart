import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Store / launch contract of the two launch apps (FixFlow, CRM), and the iOS
/// privacy manifest and Xcode Cloud Test action wiring of every store app
/// (those two plus PMS, PHR, PPM, PEM).
///
/// Reads the native project files as text; nothing is built. Each expectation is
/// something App Store Connect, Xcode Cloud or Google Play rejects, warns about
/// or silently ignores when it is missing. See
/// `docs/store/STORE-READINESS-2026-11.md` §15 and `docs/release/XCODE-CLOUD.md`.
class _LaunchApp {
  const _LaunchApp({
    required this.dir,
    required this.iosBundleId,
    required this.androidApplicationId,
    required this.displayName,
    required this.scheme,
    required this.host,
  });

  final String dir;
  final String iosBundleId;
  final String androidApplicationId;
  final String displayName;
  final String scheme;
  final String host;
}

const _apps = [
  _LaunchApp(
    dir: 'example_fixflow',
    iosBundleId: 'com.protoolbag.fixflow',
    androidApplicationId: 'com.protoolbag.protoolbag_fixflow',
    displayName: 'Protoolbag FixFlow',
    scheme: 'ptbfixflow',
    host: 'app.fixflow.protoolbag.com',
  ),
  _LaunchApp(
    dir: 'example_crm',
    iosBundleId: 'com.protoolbag.crm',
    androidApplicationId: 'com.protoolbag.protoolbag_crm',
    displayName: 'Protoolbag CRM',
    scheme: 'ptbcrm',
    host: 'app.crm.protoolbag.com',
  ),
];

/// The other store apps. They link the same shared core, so the same ML Kit
/// code is in their app binary; the privacy manifest (§15.5, §15.6) and what
/// the Xcode Cloud Test action needs are under contract here. `example` is the
/// scaffold app: no store listing, no manifest.
const _otherStoreApps = [
  'example_pms',
  'example_phr',
  'example_ppm',
  'example_pem',
];

String _read(String path) => File(path).readAsStringSync();

/// Reason codes per required-reason API category, as declared in [manifest].
Map<String, Set<String>> _declaredApiReasons(String manifest) => {
      for (final m
          in RegExp(r'<string>(NSPrivacyAccessedAPICategory\w+)</string>\s*'
                  r'<key>NSPrivacyAccessedAPITypeReasons</key>\s*'
                  r'<array>([\s\S]*?)</array>')
              .allMatches(manifest))
        m.group(1)!: {
          for (final r
              in RegExp(r'<string>([^<]+)</string>').allMatches(m.group(2)!))
            r.group(1)!,
        },
    };

/// What the app binary needs declared (ITMS-91053), in `<appDir>/ios/Runner`.
void _expectPrivacyManifestCoversTheBinary(String appDir) {
  final manifest = _read('$appDir/ios/Runner/PrivacyInfo.xcprivacy');
  // UserDefaults: the app; the other three: ML Kit (static, its own
  // manifests do not reach the bundle) and package_info_plus.
  const reasons = {
    'NSPrivacyAccessedAPICategoryUserDefaults': {'CA92.1'},
    'NSPrivacyAccessedAPICategoryFileTimestamp': {'C617.1', '3B52.1'},
    'NSPrivacyAccessedAPICategorySystemBootTime': {'35F9.1'},
    'NSPrivacyAccessedAPICategoryDiskSpace': {'E174.1'},
  };
  final declared = _declaredApiReasons(manifest);
  reasons.forEach((category, codes) {
    expect(declared[category], isNotNull, reason: '$appDir $category');
    expect(declared[category], containsAll(codes), reason: '$appDir $category');
  });
  expect(
    manifest,
    matches(RegExp(r'<key>NSPrivacyTracking</key>\s*<false/>')),
  );
  expect(
    manifest,
    matches(RegExp(r'<key>NSPrivacyTrackingDomains</key>\s*<array/>')),
  );
  // A reason only third-party SDKs may declare must not be in an app.
  expect(manifest, isNot(contains('C56D.1')));
  expect(manifest, isNot(contains('0A2A.1')));
  // The six data types Google declares for ML Kit: not linked, no tracking.
  for (final type in const [
    'DeviceID',
    'ProductInteraction',
    'PerformanceData',
    'OtherDiagnosticData',
    'OtherUserContent',
    'OtherDataTypes',
  ]) {
    expect(
      manifest,
      matches(RegExp('<string>NSPrivacyCollectedDataType$type</string>\\s*'
          '<key>NSPrivacyCollectedDataTypeLinked</key>\\s*<false/>\\s*'
          '<key>NSPrivacyCollectedDataTypeTracking</key>\\s*<false/>')),
      reason: '$appDir ML Kit $type',
    );
  }
  // Nothing in the app is used for tracking.
  expect(
    manifest,
    isNot(matches(
        RegExp(r'<key>NSPrivacyCollectedDataTypeTracking</key>\s*<true/>'))),
  );
}

/// The manifest only reaches the app bundle as a resource of the Runner target.
void _expectPrivacyManifestIsARunnerResource(String appDir) {
  final project = _read('$appDir/ios/Runner.xcodeproj/project.pbxproj');
  final buildFile =
      RegExp(r'(\w+) /\* PrivacyInfo\.xcprivacy in Resources \*/ = '
              r'\{isa = PBXBuildFile; '
              r'fileRef = (\w+) /\* PrivacyInfo\.xcprivacy \*/; \};')
          .firstMatch(project);
  expect(buildFile, isNotNull, reason: '$appDir build file');
  expect(
    project,
    contains('${buildFile!.group(2)} /* PrivacyInfo.xcprivacy */ = '
        '{isa = PBXFileReference; lastKnownFileType = text.xml; '
        'path = PrivacyInfo.xcprivacy; sourceTree = "<group>"; };'),
    reason: '$appDir file reference',
  );
  // The resources phase of the app target is the one with the asset catalog
  // (RunnerTests has no resources).
  final phases =
      RegExp(r'isa = PBXResourcesBuildPhase;[\s\S]*?files = \(([\s\S]*?)\);')
          .allMatches(project)
          .map((m) => m.group(1)!)
          .where((files) => files.contains('Assets.xcassets in Resources'))
          .toList();
  expect(phases, hasLength(1), reason: '$appDir Runner resources phase');
  expect(
    phases.single,
    contains('${buildFile.group(1)} /* PrivacyInfo.xcprivacy in Resources */'),
    reason: '$appDir resources phase',
  );
}

/// `<key>name</key>` followed by a non-empty `<string>`.
bool _hasNonEmptyString(String plist, String key) =>
    RegExp('<key>$key</key>\\s*<string>[^<]+</string>').hasMatch(plist);

void main() {
  for (final app in _apps) {
    group(app.dir, () {
      final ios = '${app.dir}/ios';
      final android = '${app.dir}/android/app';

      test('Info.plist: purpose strings, scene manifest, export compliance',
          () {
        final plist = _read('$ios/Runner/Info.plist');
        // Purpose strings App Store Connect asks for with the linked SDKs
        // (ITMS-90683): image_picker / file_picker / ML Kit input, geolocator
        // (which references the Always API), local_auth.
        for (final key in const [
          'NSCameraUsageDescription',
          'NSPhotoLibraryUsageDescription',
          'NSLocationWhenInUseUsageDescription',
          'NSLocationAlwaysAndWhenInUseUsageDescription',
          'NSFaceIDUsageDescription',
        ]) {
          expect(_hasNonEmptyString(plist, key), isTrue, reason: key);
          for (final lang in const ['en', 'tr']) {
            expect(
              _read('$ios/Runner/$lang.lproj/InfoPlist.strings'),
              matches(RegExp('"$key"\\s*=\\s*"[^"]+";')),
              reason: '$key ($lang)',
            );
          }
        }
        // UIScene life cycle (an iOS 27 SDK build does not launch without it).
        expect(plist, contains('<key>UIApplicationSceneManifest</key>'));
        expect(plist, contains('<string>FlutterSceneDelegate</string>'));
        // Export compliance answered in the binary.
        expect(
          plist,
          matches(
              RegExp(r'<key>ITSAppUsesNonExemptEncryption</key>\s*<false/>')),
        );
        // Remote push wake-up.
        expect(plist, contains('<string>remote-notification</string>'));
        expect(plist, contains('<string>${app.displayName}</string>'));
        // OAuth return scheme.
        expect(plist, contains('<string>${app.scheme}</string>'));
        expect(plist, contains('<string>${app.iosBundleId}.oauth</string>'));
        // HTTPS only.
        expect(
          plist,
          matches(RegExp(r'<key>NSAllowsArbitraryLoads</key>\s*<false/>')),
        );
      });

      test(
          'AppDelegate registers plugins and the APNs channel on the '
          'implicit engine', () {
        final delegate = _read('$ios/Runner/AppDelegate.swift');
        expect(delegate, contains('FlutterImplicitEngineDelegate'));
        final body = delegate.substring(
            delegate.indexOf('func didInitializeImplicitFlutterEngine'));
        expect(body, contains('GeneratedPluginRegistrant.register'));
        expect(body, contains('"ptb/apns"'));
        // No window / root view controller during didFinishLaunching.
        expect(delegate, isNot(contains('window?.rootViewController')));
      });

      test('entitlements: push and the associated domain', () {
        final ent = _read('$ios/Runner/Runner.entitlements');
        expect(
          ent,
          matches(RegExp(
              r'<key>aps-environment</key>\s*<string>production</string>')),
        );
        expect(ent, contains('<string>applinks:${app.host}</string>'));
        final project = _read('$ios/Runner.xcodeproj/project.pbxproj');
        // Debug, Release and Profile of the Runner target all sign with it.
        expect(
          'CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;'
              .allMatches(project)
              .length,
          3,
        );
        expect(
          'PRODUCT_BUNDLE_IDENTIFIER = ${app.iosBundleId};'
              .allMatches(project)
              .length,
          3,
        );
        expect(project, contains('PrivacyInfo.xcprivacy in Resources'));
      });

      test('privacy manifest declares the required-reason APIs in the binary',
          () {
        _expectPrivacyManifestCoversTheBinary(app.dir);
      });

      test('Xcode Cloud: post-clone script, launch smoke test, CocoaPods', () {
        final script = _read('$ios/ci_scripts/ci_post_clone.sh');
        expect(
            script, contains('tool/ci/xcode-cloud-post-clone.sh ${app.dir}'));
        expect(_read('$ios/RunnerTests/RunnerTests.swift'),
            contains('func testAppLaunchesWithFlutterView()'));
        // Shared scheme with the test target (the Test action runs it).
        final scheme = _read(
            '$ios/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme');
        expect(scheme, contains('BlueprintName = "RunnerTests"'));
        // Plugins come from CocoaPods whatever the machine's `flutter config`.
        expect(
          _read('${app.dir}/pubspec.yaml'),
          matches(RegExp(
              r'^  config:\n    enable-swift-package-manager: false$',
              multiLine: true)),
        );
        expect(File('$ios/Podfile.lock').existsSync(), isTrue);
        expect(File('$ios/ExportOptions.plist').existsSync(), isTrue);
      });

      test('AppIcon set is complete', () {
        const dir = 'Runner/Assets.xcassets/AppIcon.appiconset';
        final contents = jsonDecode(_read('$ios/$dir/Contents.json'))
            as Map<String, dynamic>;
        final images =
            (contents['images'] as List).cast<Map<String, dynamic>>();
        expect(images, isNotEmpty);
        for (final image in images) {
          final name = image['filename'] as String?;
          expect(name, isNotNull, reason: '$image');
          expect(File('$ios/$dir/$name').existsSync(), isTrue, reason: name);
        }
        expect(
          images.any(
              (i) => i['idiom'] == 'ios-marketing' && i['size'] == '1024x1024'),
          isTrue,
        );
      });

      test('Android manifest: permissions, links, icon', () {
        final manifest = _read('$android/src/main/AndroidManifest.xml');
        // Exactly these are declared by the app (plugins merge in
        // notifications, biometrics and network state). Anything else —
        // background location, camera (the system camera is an intent),
        // microphone, contacts, storage — needs a store declaration first.
        final declared = RegExp(r'<uses-permission\s+android:name="([^"]+)"')
            .allMatches(manifest)
            .map((m) => m.group(1))
            .toSet();
        expect(declared, {
          'android.permission.INTERNET',
          'android.permission.ACCESS_COARSE_LOCATION',
          'android.permission.ACCESS_FINE_LOCATION',
        });
        expect(manifest, contains('android:label="${app.displayName}"'));
        expect(manifest, contains('android:usesCleartextTraffic="false"'));
        expect(manifest, contains('android:allowBackup="false"'));
        expect(manifest, contains('android:scheme="${app.scheme}"'));
        expect(
          manifest,
          matches(RegExp('<intent-filter android:autoVerify="true">[\\s\\S]*?'
              'android:scheme="https"\\s+android:host="${app.host}"')),
        );
        expect(manifest, contains('android:icon="@mipmap/ic_launcher"'));

        final gradle = _read('$android/build.gradle.kts');
        expect(
            gradle, contains('applicationId = "${app.androidApplicationId}"'));
        // Release builds are never signed with the debug key.
        expect(gradle, isNot(contains('signingConfigs.getByName("debug")')));
      });

      test('Android launcher icon: legacy densities and the adaptive icon', () {
        final res = '$android/src/main/res';
        for (final density in const [
          'mdpi',
          'hdpi',
          'xhdpi',
          'xxhdpi',
          'xxxhdpi',
        ]) {
          for (final name in const [
            'ic_launcher.png',
            'ic_launcher_foreground.png',
          ]) {
            expect(File('$res/mipmap-$density/$name').existsSync(), isTrue,
                reason: '$density/$name');
          }
        }
        final adaptive = _read('$res/mipmap-anydpi-v26/ic_launcher.xml');
        expect(adaptive, contains('@mipmap/ic_launcher_foreground'));
        expect(adaptive, contains('@color/ic_launcher_background'));
        expect(_read('$res/values/colors.xml'),
            contains('name="ic_launcher_background"'));
      });

      test('link verification templates match the app identity', () {
        final dir = 'docs/release/app-links/${app.host}';
        final aasa = jsonDecode(_read('$dir/apple-app-site-association'))
            as Map<String, dynamic>;
        final details = ((aasa['applinks'] as Map)['details'] as List)
            .cast<Map<String, dynamic>>();
        // Team id stays a placeholder in the repository; the owner fills it.
        expect(details.single['appIDs'], ['<TEAM_ID>.${app.iosBundleId}']);
        final components =
            (details.single['components'] as List).cast<Map<String, dynamic>>();
        // Web-only pages stay in the browser (account deletion lives there).
        expect(
          components.any((c) => c['/'] == '/legal/*' && c['exclude'] == true),
          isTrue,
        );
        expect(components.last['/'], '/*');

        final links = (jsonDecode(_read('$dir/assetlinks.json')) as List).single
            as Map<String, dynamic>;
        expect(
            links['relation'], ['delegate_permission/common.handle_all_urls']);
        final target = links['target'] as Map<String, dynamic>;
        expect(target['namespace'], 'android_app');
        expect(target['package_name'], app.androidApplicationId);
        expect(
            target['sha256_cert_fingerprints'], ['<SHA256_CERT_FINGERPRINT>']);
      });
    });
  }

  for (final dir in _otherStoreApps) {
    group('$dir privacy manifest', () {
      test('declares the required-reason APIs in the binary and ML Kit data',
          () {
        _expectPrivacyManifestCoversTheBinary(dir);
      });

      test('is a resource of the Runner target', () {
        _expectPrivacyManifestIsARunnerResource(dir);
      });

      test('keeps the data the app itself collects (linked to the user)', () {
        final manifest = _read('$dir/ios/Runner/PrivacyInfo.xcprivacy');
        for (final type in [
          'Name',
          'EmailAddress',
          'PhoneNumber',
          'UserID',
          'DeviceID',
          'PhotosorVideos',
          'OtherUserContent',
          'CrashData',
          'PreciseLocation',
          // Payslips.
          if (dir == 'example_phr') 'OtherFinancialInfo',
        ]) {
          expect(
            manifest,
            matches(
                RegExp('<string>NSPrivacyCollectedDataType$type</string>\\s*'
                    '<key>NSPrivacyCollectedDataTypeLinked</key>\\s*<true/>')),
            reason: '$dir $type',
          );
        }
      });
    });
  }

  for (final dir in _otherStoreApps) {
    test('$dir Xcode Cloud Test action: launch smoke test in the Runner scheme',
        () {
      final ios = '$dir/ios';
      expect(_read('$ios/ci_scripts/ci_post_clone.sh'),
          contains('tool/ci/xcode-cloud-post-clone.sh $dir'));
      expect(_read('$ios/RunnerTests/RunnerTests.swift'),
          contains('func testAppLaunchesWithFlutterView()'));
      // The shared scheme's Test action runs the test target, not skipped.
      final scheme =
          _read('$ios/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme');
      expect(
        scheme,
        matches(RegExp(r'<TestableReference\s+skipped = "NO"[\s\S]*?'
            r'BlueprintName = "RunnerTests"')),
      );
      // Hosted in the app: the app is launched before the test runs, so a
      // crash at launch fails the action.
      final project = _read('$ios/Runner.xcodeproj/project.pbxproj');
      expect(project, contains('RunnerTests.swift in Sources'));
      expect(
        project,
        contains(r'TEST_HOST = "$(BUILT_PRODUCTS_DIR)/Runner.app/'
            r'$(BUNDLE_EXECUTABLE_FOLDER_PATH)/Runner";'),
      );
      // The simulator build links ML Kit only through the shared helper.
      expect(_read('$ios/Podfile'), contains('ptb_mlkit_simulator_patch'));
    });
  }

  for (final dir in _otherStoreApps) {
    test('$dir: CocoaPods pinned, Podfile.lock is the full resolution', () {
      expect(
        _read('$dir/pubspec.yaml'),
        matches(RegExp(r'^  config:\n    enable-swift-package-manager: false$',
            multiLine: true)),
      );
      // The short file listed only the pods that have no Swift package; a
      // plugin with one (shared_preferences) is in the full resolution only.
      final lock = _read('$dir/ios/Podfile.lock');
      expect(lock, contains('shared_preferences_foundation'));
      expect(lock, contains('GoogleMLKit/MLKitCore (9.0.0)'));
    });
  }

  test('the six store apps resolve to the same pods: one Podfile.lock, byte '
      'for byte', () {
    // Every iOS plugin comes from the shared core, the six Podfiles are the
    // same file and the lock is written by a plain `pod install` with Swift
    // packages off. A lock that differs was resolved another way (Swift
    // packages on, another CocoaPods version, a partial install) — or the app
    // got a plugin of its own; only then take it out of this comparison.
    final dirs = [for (final app in _apps) app.dir, ..._otherStoreApps];
    final reference = File('${dirs.first}/ios/Podfile.lock').readAsBytesSync();
    final podfile = _read('${dirs.first}/ios/Podfile');
    for (final dir in dirs.skip(1)) {
      expect(_read('$dir/ios/Podfile'), podfile,
          reason: '$dir/ios/Podfile differs from ${dirs.first}');
      expect(
        File('$dir/ios/Podfile.lock').readAsBytesSync(),
        orderedEquals(reference),
        reason: '$dir/ios/Podfile.lock differs from ${dirs.first} — run a '
            'plain `pod install` in $dir/ios (pubspec pin on)',
      );
    }
  });

  test('launch apps: the privacy manifest is a resource of the Runner target',
      () {
    for (final app in _apps) {
      _expectPrivacyManifestIsARunnerResource(app.dir);
    }
  });
}
