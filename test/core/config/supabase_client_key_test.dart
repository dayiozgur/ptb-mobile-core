import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// Mobile builds carry the publishable key since the legacy JWT keys were
/// disabled (2026-11-17). These tests pin (1) the fail-fast guard and (2) how
/// the real Supabase client puts that key on the wire.
void main() {
  // Synthetic values only — shaped like the real kinds, never real keys.
  const publishable = 'sb_publishable_TESTONLYtestonlyTESTONLY';
  const secret = 'sb_secret_' 'test-only';
  final legacyJwt = [
    base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}')),
    base64Url.encode(utf8.encode('{"role":"anon"}')),
    'c2lnbmF0dXJl',
  ].join('.');

  group('classifySupabaseClientKey', () {
    test('publishable / secret / legacy JWT / empty / other', () {
      expect(classifySupabaseClientKey(publishable),
          SupabaseClientKeyKind.publishable);
      expect(classifySupabaseClientKey(secret), SupabaseClientKeyKind.secret);
      expect(classifySupabaseClientKey(legacyJwt),
          SupabaseClientKeyKind.legacyJwt);
      expect(classifySupabaseClientKey('  '), SupabaseClientKeyKind.empty);
      expect(classifySupabaseClientKey('placeholder-anon-key'),
          SupabaseClientKeyKind.other);
    });

    test('surrounding whitespace from .env does not change the kind', () {
      expect(classifySupabaseClientKey(' $publishable\n'),
          SupabaseClientKeyKind.publishable);
    });
  });

  group('ensureUsableSupabaseClientKey', () {
    test('publishable key passes', () {
      expect(() => ensureUsableSupabaseClientKey(publishable), returnsNormally);
    });

    test('test doubles / CI placeholders pass (server is the judge)', () {
      expect(() => ensureUsableSupabaseClientKey('k'), returnsNormally);
    });

    for (final c in [
      (name: 'legacy JWT', kind: SupabaseClientKeyKind.legacyJwt),
      (name: 'secret key', kind: SupabaseClientKeyKind.secret),
      (name: 'empty', kind: SupabaseClientKeyKind.empty),
    ]) {
      test('${c.name} is refused before any network call', () {
        final key = switch (c.kind) {
          SupabaseClientKeyKind.legacyJwt => legacyJwt,
          SupabaseClientKeyKind.secret => secret,
          _ => '',
        };
        expect(
          () => ensureUsableSupabaseClientKey(key),
          throwsA(isA<UnusableSupabaseKeyException>()
              .having((e) => e.kind, 'kind', c.kind)
              // The message never echoes the value.
              .having((e) => key.isNotEmpty && e.toString().contains(key),
                  'leaks value', isFalse)),
        );
      });
    }
  });

  group('wire format with the publishable key (real supabase client)', () {
    late List<http.BaseRequest> sent;
    late sb.SupabaseClient client;

    setUp(() {
      sent = [];
      final mock = MockClient((req) async {
        sent.add(req);
        final isFn = req.url.path.contains('/functions/v1/');
        return http.Response(isFn ? '{"ok":true}' : '[]', 200,
            headers: {'content-type': 'application/json'}, request: req);
      });
      client = sb.SupabaseClient(
        'https://example-project.supabase.co',
        publishable,
        httpClient: mock,
        authOptions: const sb.AuthClientOptions(autoRefreshToken: false),
      );
    });

    tearDown(() => client.dispose());

    test(
        'Edge Function call without a session: key only as apikey, '
        'no Authorization header', () async {
      await client.functions.invoke('log-client-error', body: {'events': []});

      final req = sent.singleWhere((r) => r.url.path.endsWith('/log-client-error'));
      expect(req.headers['apikey'], publishable);
      expect(req.headers.containsKey('Authorization'), isFalse,
          reason: 'a publishable key sent as Bearer is refused by verify_jwt');
    });

    test('REST call without a session carries the publishable key as apikey',
        () async {
      await client.from('platform_app_configs').select('id');

      final req = sent.singleWhere((r) => r.url.path.contains('/rest/v1/'));
      expect(req.headers['apikey'], publishable);
      // If the library adds a Bearer, it is the same value as apikey (the
      // gateway accepts that pairing) — never a JWT.
      final auth = req.headers['Authorization'] ?? req.headers['authorization'];
      if (auth != null) expect(auth, 'Bearer $publishable');
    });
  });
}
