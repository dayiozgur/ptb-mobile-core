import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../di/service_locator.dart';
import '../observability/error_reporting_service.dart';

/// Outcome of the root / jailbreak heuristics.
class DeviceIntegrityResult {
  /// Names of the checks that fired (e.g. `su_binary`, `jailbreak_files`). Empty = nothing found.
  final List<String> firedChecks;
  const DeviceIntegrityResult(this.firedChecks);

  bool get compromised => firedChecks.isNotEmpty;
}

/// **Root / jailbreak detection (MASVS-RESILIENCE) - advisory only.**
///
/// Runs simple native heuristics once per session. On a rooted / jailbroken device it
///  - raises [showWarning] so the shell shows one dismissible banner, and
///  - sends ONE no-PII event: platform + names of the checks that fired (no device id,
///    no paths, no user data).
/// It NEVER blocks or limits the app: the checks are easily bypassed and a false positive must
/// not lock a user out. Why not a package: see docs/security/INTEGRITY-ATTESTATION-DESIGN.md
/// (the maintained candidates either add location permissions or ship a native build chain;
/// a server-verified Play Integrity / App Attest check is the real control and is designed there).
class DeviceIntegrity {
  static const MethodChannel _channel = MethodChannel('protoolbag_core/security');

  final Future<List<String>> Function() _runChecks;
  final void Function(List<String> firedChecks)? _report;
  final bool Function() _supportedPlatform;

  DeviceIntegrity({
    Future<List<String>> Function()? runChecks,
    void Function(List<String> firedChecks)? reporter,
    bool Function()? supportedPlatform,
  })  : _runChecks = runChecks ?? _nativeChecks,
        _report = reporter ?? _defaultReport,
        _supportedPlatform = supportedPlatform ?? _isMobile;

  /// True while the banner should be visible (set once per session, cleared by [dismiss]).
  final ValueNotifier<bool> showWarning = ValueNotifier<bool>(false);

  DeviceIntegrityResult? _result;
  Future<DeviceIntegrityResult>? _running;

  DeviceIntegrityResult? get result => _result;

  /// Runs the check once per session (later calls return the first result). Never throws.
  Future<DeviceIntegrityResult> run() => _running ??= _evaluate();

  Future<DeviceIntegrityResult> _evaluate() async {
    var fired = <String>[];
    try {
      if (_supportedPlatform()) fired = await _runChecks();
    } catch (_) {
      fired = const []; // probe unavailable -> treat as "nothing found"
    }
    final result = DeviceIntegrityResult(List.unmodifiable(fired));
    _result = result;
    if (result.compromised) {
      showWarning.value = true;
      try {
        _report?.call(result.firedChecks);
      } catch (_) {
        // reporting never breaks the app
      }
    }
    return result;
  }

  /// User closed the banner; it does not come back this session.
  void dismiss() => showWarning.value = false;

  static bool _isMobile() {
    try {
      return Platform.isAndroid || Platform.isIOS;
    } catch (_) {
      return false;
    }
  }

  static Future<List<String>> _nativeChecks() async {
    final r = await _channel.invokeMethod<List<dynamic>>('rootChecks');
    return (r ?? const []).cast<String>();
  }

  static void _defaultReport(List<String> checks) {
    if (!sl.isRegistered<ErrorReportingService>()) return;
    sl<ErrorReportingService>().capture(
      'device_integrity_compromised',
      level: 'warn',
      contextRef: 'security.integrity',
      extraMeta: {'kind': 'device_integrity', 'checks': checks},
    );
  }
}
