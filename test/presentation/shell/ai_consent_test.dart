import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/supabase_fakes.dart';
import '../../helpers/widget_test_helpers.dart';

class _MemStorage extends Mock implements SecureStorage {
  final map = <String, String>{};
  @override
  Future<String?> read(String key) async => map[key];
  @override
  Future<void> write({required String key, required String value}) async =>
      map[key] = value;
  @override
  Future<void> delete(String key) async => map.remove(key);
}

void main() {
  late _MemStorage storage;
  String? user;
  String? tenant;
  late AiConsentService svc;

  setUp(() {
    storage = _MemStorage();
    user = 'u1';
    tenant = 't1';
    svc = AiConsentService(
        storage: storage, userId: () => user, tenantId: () => tenant);
    registerFake<LocalizationService>(buildFakeLocalization());
  });

  test('no consent until accepted; revoke clears it', () async {
    expect(await svc.hasConsent(), isFalse);
    await svc.accept();
    expect(await svc.hasConsent(), isTrue);
    await svc.revoke();
    expect(await svc.hasConsent(), isFalse);
  });

  test('consent is per user and per tenant', () async {
    await svc.accept();
    tenant = 't2';
    expect(await svc.hasConsent(), isFalse);
    tenant = 't1';
    user = 'u2';
    expect(await svc.hasConsent(), isFalse);
    user = null;
    expect(await svc.hasConsent(), isFalse);
  });

  test('send is blocked (nothing invoked) until consent is accepted',
      () async {
    final h = SupabaseHarness();
    h.stubFunction('ai-assistant', data: {'answer': 'ok'});
    final ai = AiAssistantService(supabase: h.client, consent: svc);

    final blocked = await ai.send('hi', platformCode: 'PHR');
    expect(blocked.isError, isTrue);
    // capturedFunctionBody throws when the function was never invoked.
    expect(() => h.capturedFunctionBody('ai-assistant'), throwsA(anything));

    await svc.accept();
    final ok = await ai.send('hi', platformCode: 'PHR');
    expect(ok.isError, isFalse);
    expect(h.capturedFunctionBody('ai-assistant'), isNotNull);

    await svc.revoke();
    expect((await ai.send('hi', platformCode: 'PHR')).isError, isTrue);
  });

  testWidgets('sheet resolves false on decline and true on accept',
      (tester) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => TextButton(
          onPressed: () async => result = await showAiConsentSheet(ctx),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('ai.consent.title'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ai.consent.decline')));
    await tester.pumpAndSettle();
    expect(result, isFalse);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ai.consent.accept')));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });
}
