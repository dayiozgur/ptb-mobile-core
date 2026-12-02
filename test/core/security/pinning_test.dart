import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:protoolbag_core/protoolbag_core.dart' hide PlatformException;

// Clearly fake labels, NOT real hashes: the logic only compares strings.
const _pinA = 'TEST-PIN-A';
const _pinB = 'TEST-PIN-B';
const _other = 'TEST-OTHER';

final _before = DateTime.utc(2027, 6, 1);
final _after = DateTime.utc(2028, 1, 1);

PinPolicy _policy(PinningMode mode) => PinPolicy(
      mode: mode,
      expiresAt: DateTime.utc(2027, 12, 1),
      rules: const [
        PinRule(domain: 'example.test', spkiSha256: {_pinA, _pinB}),
        PinRule(domain: 'exact.test', includeSubdomains: false, spkiSha256: {_pinA}),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PinPolicy.evaluate', () {
    final p = _policy(PinningMode.enforce);

    test('matching pin (any one of the chain) -> match', () {
      expect(p.evaluate('api.example.test', [_other, _pinB], _before), PinDecision.match);
      expect(p.evaluate('example.test', [_pinA], _before), PinDecision.match);
    });

    test('mismatching chain -> mismatch', () {
      expect(p.evaluate('api.example.test', [_other], _before), PinDecision.mismatch);
    });

    test('expired pins -> expired, even for a mismatching chain (fail-open)', () {
      expect(p.evaluate('api.example.test', [_other], _after), PinDecision.expired);
      expect(p.evaluate('api.example.test', [_other], DateTime.utc(2027, 12, 1)),
          PinDecision.expired);
    });

    test('unreadable chain -> probeFailed (fail-open)', () {
      expect(p.evaluate('api.example.test', null, _before), PinDecision.probeFailed);
      expect(p.evaluate('api.example.test', const [], _before), PinDecision.probeFailed);
    });

    test('hosts outside the rules are not pinned; includeSubdomains is respected', () {
      expect(p.evaluate('other.test', [_other], _before), PinDecision.notPinned);
      expect(p.evaluate('notexample.test', [_other], _before), PinDecision.notPinned);
      expect(p.evaluate('sub.exact.test', [_other], _before), PinDecision.notPinned);
      expect(p.evaluate('EXACT.test', [_other], _before), PinDecision.mismatch);
    });
  });

  group('shipped policy', () {
    test('report-only, expires roughly 12 months after 2026-12-02, pins look like SHA-256', () {
      expect(kDefaultPinPolicy.mode, PinningMode.reportOnly);
      expect(kDefaultPinPolicy.expiresAt.isAfter(DateTime.utc(2027, 10, 1)), isTrue);
      expect(kDefaultPinPolicy.expiresAt.isBefore(DateTime.utc(2028, 3, 1)), isTrue);
      for (final pin in [...kSupabasePins, ...kProtoolbagPins]) {
        expect(pin.length, 44);
        expect(pin.endsWith('='), isTrue);
      }
      // intermediate + root + at least one backup per domain
      expect(kSupabasePins.length, greaterThanOrEqualTo(3));
      expect(kProtoolbagPins.length, greaterThanOrEqualTo(3));
      expect(kDefaultPinPolicy.ruleFor('gzdhnonhjnxjpqcnrohu.supabase.co'), isNotNull);
      expect(kDefaultPinPolicy.ruleFor('app.crm.protoolbag.com'), isNotNull);
      expect(kDefaultPinPolicy.ruleFor('example.com'), isNull);
    });

    test('the Dart pins and expiry equal the pin-set of every app network_security_config', () {
      for (final app in ['pms', 'phr', 'crm', 'ppm', 'fixflow', 'pem']) {
        final xml = File('example_$app/android/app/src/main/res/xml/network_security_config.xml')
            .readAsStringSync();
        for (final pin in [...kSupabasePins, ...kProtoolbagPins]) {
          expect(xml.contains('>$pin</pin>'), isTrue, reason: 'example_$app misses a pin');
        }
        final pinCount = RegExp('<pin digest="SHA-256">').allMatches(xml).length;
        expect(pinCount, kSupabasePins.length + kProtoolbagPins.length, reason: 'example_$app');
        final expiry = kPinsExpireAt;
        final iso = '${expiry.year}-${expiry.month.toString().padLeft(2, '0')}-'
            '${expiry.day.toString().padLeft(2, '0')}';
        expect('expiration="$iso"'.allMatches(xml).length, 2, reason: 'example_$app expiry');
      }
    });
  });

  group('CertificatePinGuard', () {
    late List<String> probed;
    late List<PinMismatchEvent> reported;

    CertificatePinGuard guard(
      PinningMode mode, {
      required Future<List<String>> Function(String) chain,
      DateTime? now,
    }) {
      probed = [];
      reported = [];
      return CertificatePinGuard(
        policy: _policy(mode),
        chainProvider: (h) {
          probed.add(h);
          return chain(h);
        },
        reporter: reported.add,
        now: () => now ?? _before,
      );
    }

    test('report-only: mismatch is reported once (no PII) and the request continues', () async {
      final g = guard(PinningMode.reportOnly, chain: (_) async => [_other, 'XXXXXXXXYYYY']);
      final client = PinnedHttpClient(
        g,
        MockClient((_) async => http.Response('ok', 200)),
      );
      final r1 = await client.get(Uri.parse('https://api.example.test/x'));
      expect(r1.statusCode, 200);
      await Future<void>.delayed(Duration.zero); // background probe
      final r2 = await client.get(Uri.parse('https://api.example.test/y'));
      expect(r2.statusCode, 200);
      await Future<void>.delayed(Duration.zero);

      expect(reported, hasLength(1));
      expect(reported.single.host, 'api.example.test');
      expect(reported.single.mode, PinningMode.reportOnly);
      expect(reported.single.observedPrefixes, ['TEST-OTH', 'XXXXXXXX']);
    });

    test('enforce: mismatch blocks the request', () async {
      final g = guard(PinningMode.enforce, chain: (_) async => [_other]);
      var sent = 0;
      final client = PinnedHttpClient(g, MockClient((_) async {
        sent++;
        return http.Response('ok', 200);
      }));
      await expectLater(
        client.get(Uri.parse('https://api.example.test/x')),
        throwsA(isA<CertificatePinException>()),
      );
      expect(sent, 0);
      expect(reported, hasLength(1));
      expect(reported.single.mode, PinningMode.enforce);
    });

    test('enforce: matching pin lets the request through, probe is cached', () async {
      final g = guard(PinningMode.enforce, chain: (_) async => [_other, _pinA]);
      final client = PinnedHttpClient(g, MockClient((_) async => http.Response('ok', 200)));
      expect((await client.get(Uri.parse('https://api.example.test/x'))).statusCode, 200);
      expect((await client.get(Uri.parse('https://api.example.test/y'))).statusCode, 200);
      expect(probed, ['api.example.test']);
      expect(reported, isEmpty);
    });

    test('expired pins: no probe, nothing blocked, nothing reported - in both modes', () async {
      for (final mode in PinningMode.values) {
        final g = guard(mode, chain: (_) async => [_other], now: _after);
        final client = PinnedHttpClient(g, MockClient((_) async => http.Response('ok', 200)));
        expect((await client.get(Uri.parse('https://api.example.test/x'))).statusCode, 200);
        expect(probed, isEmpty, reason: 'mode $mode');
        expect(reported, isEmpty);
        expect(await g.check('api.example.test'), PinDecision.expired);
      }
    });

    test('probe failure fails open even when enforcing', () async {
      final g = guard(PinningMode.enforce, chain: (_) async => throw StateError('offline'));
      final client = PinnedHttpClient(g, MockClient((_) async => http.Response('ok', 200)));
      expect((await client.get(Uri.parse('https://api.example.test/x'))).statusCode, 200);
      expect(reported, isEmpty);
    });

    test('hosts that are not pinned are never probed', () async {
      final g = guard(PinningMode.enforce, chain: (_) async => [_other]);
      final client = PinnedHttpClient(g, MockClient((_) async => http.Response('ok', 200)));
      expect((await client.get(Uri.parse('https://elsewhere.test/x'))).statusCode, 200);
      expect(probed, isEmpty);
    });

    test('platform pin-set rejection counts as a mismatch', () async {
      final g = guard(PinningMode.reportOnly, chain: (_) async => throw const PinRejectedByPlatform());
      expect(await g.check('api.example.test'), PinDecision.mismatch);
      expect(reported.single.platformRejected, isTrue);
    });

    test('concurrent checks share one probe', () async {
      final g = guard(PinningMode.enforce, chain: (_) async => [_pinB]);
      final results = await Future.wait([
        g.check('api.example.test'),
        g.check('api.example.test'),
        g.check('api.example.test'),
      ]);
      expect(results, everyElement(PinDecision.match));
      expect(probed, hasLength(1));
    });

    test('a throwing reporter never breaks networking', () async {
      final g = CertificatePinGuard(
        policy: _policy(PinningMode.reportOnly),
        chainProvider: (_) async => [_other],
        reporter: (_) => throw StateError('reporter down'),
        now: () => _before,
      );
      expect(await g.check('api.example.test'), PinDecision.mismatch);
    });

    test('Dio interceptor rejects in enforce mode only', () async {
      final g = guard(PinningMode.enforce, chain: (_) async => [_other]);
      final dio = Dio(BaseOptions(baseUrl: 'https://api.example.test'))
        ..interceptors.add(CertificatePinInterceptor(g));
      await expectLater(
        dio.get<dynamic>('/x'),
        throwsA(isA<DioException>()
            .having((e) => e.type, 'type', DioExceptionType.badCertificate)),
      );
    });
  });

  group('NativeChainProbe (channel contract)', () {
    const channel = MethodChannel('protoolbag_core/security');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('returns the chain hashes from the native side', () async {
      MethodCall? seen;
      messenger.setMockMethodCallHandler(channel, (call) async {
        seen = call;
        return <Object?>[_pinA, _other];
      });
      expect(await NativeChainProbe.chain('api.example.test'), [_pinA, _other]);
      expect(seen!.method, 'chainSpkiSha256');
      expect((seen!.arguments as Map)['host'], 'api.example.test');
    });

    test('PIN_REJECTED maps to PinRejectedByPlatform, other errors propagate', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'PIN_REJECTED');
      });
      await expectLater(NativeChainProbe.chain('h.test'), throwsA(isA<PinRejectedByPlatform>()));

      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'PROBE_FAILED');
      });
      await expectLater(NativeChainProbe.chain('h.test'), throwsA(isA<PlatformException>()));
    });
  });
}
