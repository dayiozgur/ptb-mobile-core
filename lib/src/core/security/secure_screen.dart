import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// **Screenshot / app-switcher protection (MASVS-STORAGE).**
///
///  - Android: `FLAG_SECURE` on the window blocks screenshots, screen recording and hides the
///    recents thumbnail. Reference-counted: every [acquire] needs one [release], the flag
///    goes off when the last holder releases (so a protected screen opening over another
///    protected screen does not unprotect on pop).
///  - iOS: a blur overlay covers the window whenever the app becomes inactive (app switcher,
///    control centre). [installAppSwitcherBlur] is called once at startup for ALL apps.
///    iOS cannot block screenshots without private API; the blur is the control there.
///
/// Implemented in the core's own native plugin (`protoolbag_core/security` channel, ~40
/// lines per platform) instead of a package: `screen_protector` (Apache-2.0) was evaluated,
/// but its Android half is Kotlin and does not compile with this repo's
/// `android.builtInKotlin=false` apps on AGP 9. Not verified on a device in this repository's CI.
class SecureScreen {
  SecureScreen._();

  /// Test seam: replaces the platform calls.
  @visibleForTesting
  static SecureScreenBackend backend = _PluginBackend();

  /// Test seam: replaces the platform check.
  @visibleForTesting
  static bool Function() isAndroid = () => _safe(() => Platform.isAndroid);
  @visibleForTesting
  static bool Function() isIOS = () => _safe(() => Platform.isIOS);

  static int _holders = 0;
  static bool _blurInstalled = false;

  @visibleForTesting
  static int get holders => _holders;

  /// iOS only: blur the window when the app goes inactive. Idempotent, never throws.
  static Future<void> installAppSwitcherBlur() async {
    if (_blurInstalled || !isIOS()) return;
    _blurInstalled = true;
    try {
      await backend.blurOn();
    } catch (_) {
      _blurInstalled = false;
    }
  }

  /// Android: turn FLAG_SECURE on (first holder). iOS: the blur from
  /// [installAppSwitcherBlur] already applies, nothing more to do. Never throws.
  static Future<void> acquire() async {
    _holders++;
    if (_holders == 1 && isAndroid()) {
      try {
        await backend.secureOn();
      } catch (_) {}
    }
  }

  static Future<void> release() async {
    if (_holders == 0) return;
    _holders--;
    if (_holders == 0 && isAndroid()) {
      try {
        await backend.secureOff();
      } catch (_) {}
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _holders = 0;
    _blurInstalled = false;
  }

  static bool _safe(bool Function() f) {
    try {
      return f();
    } catch (_) {
      return false;
    }
  }
}

/// Platform calls behind [SecureScreen] (fakeable in tests).
abstract class SecureScreenBackend {
  Future<void> secureOn();
  Future<void> secureOff();
  Future<void> blurOn();
}

class _PluginBackend implements SecureScreenBackend {
  static const MethodChannel _channel = MethodChannel('protoolbag_core/security');

  @override
  Future<void> secureOn() => _channel.invokeMethod<void>('secureOn');
  @override
  Future<void> secureOff() => _channel.invokeMethod<void>('secureOff');
  @override
  Future<void> blurOn() => _channel.invokeMethod<void>('blurOn');
}

/// Marks [child] (a whole screen or app) as protected for as long as it is in the tree.
class SecureScreenGuard extends StatefulWidget {
  final Widget child;
  final bool enabled;

  const SecureScreenGuard({super.key, required this.child, this.enabled = true});

  @override
  State<SecureScreenGuard> createState() => _SecureScreenGuardState();
}

class _SecureScreenGuardState extends State<SecureScreenGuard> {
  bool _held = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant SecureScreenGuard old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.enabled && !_held) {
      _held = true;
      SecureScreen.acquire();
    } else if (!widget.enabled && _held) {
      _held = false;
      SecureScreen.release();
    }
  }

  @override
  void dispose() {
    if (_held) SecureScreen.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
