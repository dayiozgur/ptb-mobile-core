import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'pin_policy.dart';

/// Reads the SPKI SHA-256 hashes (base64) of the certificate chain a host serves, leaf first.
/// Throws when the chain cannot be read.
typedef ChainSpkiProvider = Future<List<String>> Function(String host);

/// No-PII description of a pin mismatch, handed to the reporter.
class PinMismatchEvent {
  final String host;
  final PinningMode mode;

  /// 8-char prefixes of the observed SPKI hashes (public CA data; helps diagnosing a CA change).
  final List<String> observedPrefixes;

  /// True when the platform pin-set of `network_security_config` rejected the probe already.
  final bool platformRejected;

  const PinMismatchEvent({
    required this.host,
    required this.mode,
    required this.observedPrefixes,
    this.platformRejected = false,
  });
}

typedef PinMismatchReporter = void Function(PinMismatchEvent event);

/// Thrown in [PinningMode.enforce] when the chain of a pinned host matches no pin.
class CertificatePinException implements Exception {
  final String host;
  const CertificatePinException(this.host);

  @override
  String toString() => 'CertificatePinException: untrusted certificate chain for $host';
}

/// Raised by a [ChainSpkiProvider] when the platform itself rejected the chain on its pins.
class PinRejectedByPlatform implements Exception {
  const PinRejectedByPlatform();
}

/// The brain of pinning: client-agnostic (used by the http client wrapper and the Dio
/// interceptor), testable without a network.
///
/// Per host it probes the served chain at most once per [successTtl] (a mismatch is re-probed
/// after [mismatchTtl]); concurrent callers share one probe. A mismatch is reported once per
/// host and session. Probe failures never block (fail-open).
class CertificatePinGuard {
  final PinPolicy policy;
  final ChainSpkiProvider _chain;
  final PinMismatchReporter? _report;
  final DateTime Function() _now;
  final Duration successTtl;
  final Duration mismatchTtl;

  final Map<String, _Entry> _cache = {};
  final Map<String, Future<PinDecision>> _inflight = {};
  final Set<String> _reported = {};

  CertificatePinGuard({
    required this.policy,
    required ChainSpkiProvider chainProvider,
    PinMismatchReporter? reporter,
    DateTime Function()? now,
    this.successTtl = const Duration(minutes: 15),
    this.mismatchTtl = const Duration(minutes: 1),
  })  : _chain = chainProvider,
        _report = reporter,
        _now = now ?? DateTime.now;

  /// Whether a request to [host] has to wait for the verdict (only when enforcing).
  bool get blocksOnMismatch => policy.mode == PinningMode.enforce;

  Future<PinDecision> check(String host) {
    final h = host.toLowerCase();
    if (policy.ruleFor(h) == null) return Future.value(PinDecision.notPinned);
    if (policy.isExpired(_now())) return Future.value(PinDecision.expired);

    final cached = _cache[h];
    if (cached != null && _now().isBefore(cached.until)) {
      return Future.value(cached.decision);
    }
    // NB: the callback must not return the removed future (whenComplete would wait on itself).
    return _inflight[h] ??= _probe(h).whenComplete(() {
      _inflight.remove(h);
    });
  }

  /// Convenience for clients: waits in enforce mode and throws on mismatch; in report-only
  /// mode the probe runs in the background and the request is never delayed.
  Future<void> guardRequest(String host) async {
    if (blocksOnMismatch) {
      final decision = await check(host);
      if (decision == PinDecision.mismatch) throw CertificatePinException(host);
    } else {
      unawaited(check(host).catchError((_) => PinDecision.probeFailed));
    }
  }

  Future<PinDecision> _probe(String host) async {
    List<String>? chain;
    var platformRejected = false;
    try {
      chain = await _chain(host);
    } on PinRejectedByPlatform {
      platformRejected = true;
    } catch (_) {
      chain = null; // unreadable -> fail-open
    }

    final decision = platformRejected
        ? PinDecision.mismatch
        : policy.evaluate(host, chain, _now());

    final ttl = decision == PinDecision.mismatch ? mismatchTtl : successTtl;
    _cache[host] = _Entry(decision, _now().add(ttl));

    if (decision == PinDecision.mismatch && _reported.add(host)) {
      try {
        _report?.call(PinMismatchEvent(
          host: host,
          mode: policy.mode,
          observedPrefixes: (chain ?? const <String>[])
              .map((h) => h.length >= 8 ? h.substring(0, 8) : h)
              .toList(growable: false),
          platformRejected: platformRejected,
        ));
      } catch (_) {
        // Reporting must never break networking.
      }
    }
    return decision;
  }

  @visibleForTesting
  void clearCache() {
    _cache.clear();
    _reported.clear();
  }
}

class _Entry {
  final PinDecision decision;
  final DateTime until;
  _Entry(this.decision, this.until);
}

/// Production [ChainSpkiProvider]: the native probe of the core plugin.
/// Android/iOS only; anywhere else (desktop, web, tests) it throws, which the guard treats
/// as "unreadable" (fail-open).
class NativeChainProbe {
  static const MethodChannel channel = MethodChannel('protoolbag_core/security');

  static Future<List<String>> chain(String host) async {
    try {
      final result = await channel.invokeMethod<List<dynamic>>(
        'chainSpkiSha256',
        {'host': host, 'port': 443, 'timeoutMs': 8000},
      );
      return (result ?? const []).cast<String>();
    } on PlatformException catch (e) {
      if (e.code == 'PIN_REJECTED') throw const PinRejectedByPlatform();
      rethrow;
    }
  }
}
