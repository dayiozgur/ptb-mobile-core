import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Store / launch contract of the two launch apps (FixFlow, CRM).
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

String _read(String path) => File(path).readAsStringSync();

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
        final manifest = _read('$ios/Runner/PrivacyInfo.xcprivacy');
        // UserDefaults: the app; the other three: ML Kit (static, its own
        // manifests do not reach the bundle) and package_info_plus.
        const reasons = {
          'NSPrivacyAccessedAPICategoryUserDefaults': 'CA92.1',
          'NSPrivacyAccessedAPICategoryFileTimestamp': 'C617.1',
          'NSPrivacyAccessedAPICategorySystemBootTime': '35F9.1',
          'NSPrivacyAccessedAPICategoryDiskSpace': 'E174.1',
        };
        reasons.forEach((category, reason) {
          expect(
            manifest,
            matches(RegExp('<string>$category</string>\\s*'
                '<key>NSPrivacyAccessedAPITypeReasons</key>\\s*'
                '<array>[^/]*<string>$reason</string>')),
            reason: category,
          );
        });
        expect(
          manifest,
          matches(RegExp(r'<key>NSPrivacyTracking</key>\s*<false/>')),
        );
        // A reason only third-party SDKs may declare must not be in an app.
        expect(manifest, isNot(contains('C56D.1')));
        expect(manifest, isNot(contains('0A2A.1')));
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
}
