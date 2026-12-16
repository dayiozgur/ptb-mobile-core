import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show FunctionException, PostgrestException;

import '../../helpers/supabase_fakes.dart';

void main() {
  late SupabaseHarness h;
  String? user;
  String? tenant;
  late ProjectCreateRightService svc;

  setUp(() {
    h = SupabaseHarness();
    user = 'u1';
    tenant = 't1';
    svc = ProjectCreateRightService(
      supabase: h.client,
      userId: () => user,
      tenantId: () => tenant,
    );
  });

  void verifyCalls(int n) => verify(
        () => h.client.rpc<dynamic>(
          'fn_has_permission',
          params: {'p_code': 'ppm.project.manage'},
        ),
      ).called(n);

  test('another type: true, no call', () async {
    expect(await svc.mayCreate('ticket'), isTrue);
    expect(await svc.mayCreate(null), isTrue);
    verifyNever(
      () => h.client.rpc<dynamic>(any(), params: any(named: 'params')),
    );
  });

  test(
    'project with the right: true, asked once per person and tenant',
    () async {
      h.stubRpc('fn_has_permission', result: true);
      expect(await svc.mayCreate('project'), isTrue);
      expect(await svc.mayCreate('project'), isTrue);
      verifyCalls(1);
    },
  );

  test('arge_proje is guarded too', () async {
    h.stubRpc('fn_has_permission', result: false);
    expect(await svc.mayCreate('arge_proje'), isFalse);
    verifyCalls(1);
  });

  test('project without the right: false, asked once', () async {
    h.stubRpc('fn_has_permission', result: false);
    expect(await svc.mayCreate('project'), isFalse);
    expect(await svc.mayCreate('project'), isFalse);
    verifyCalls(1);
  });

  test(
    'failed question: null (unknown, not a refusal), not remembered',
    () async {
      h.stubRpc(
        'fn_has_permission',
        error: const PostgrestException(message: 'down', code: '500'),
      );
      expect(await svc.mayCreate('project'), isNull);
      h.stubRpc('fn_has_permission', result: true);
      expect(await svc.mayCreate('project'), isTrue);
    },
  );

  test(
    'a tenant change or another person asks again; invalidate too',
    () async {
      h.stubRpc('fn_has_permission', result: true);
      await svc.mayCreate('project');
      tenant = 't2';
      await svc.mayCreate('project');
      user = 'u2';
      await svc.mayCreate('project');
      verifyCalls(3);
      svc.invalidate();
      await svc.mayCreate('project');
      verifyCalls(
          1); // the one after invalidate (mocktail counts unverified calls)
    },
  );

  test('signed out: false without a call', () async {
    user = null;
    expect(await svc.mayCreate('project'), isNull);
    verifyNever(
      () => h.client.rpc<dynamic>(any(), params: any(named: 'params')),
    );
  });

  test('a reset signal (sign-out / tenant stream) clears the answer', () async {
    final signal = StreamController<Object?>.broadcast();
    final s = ProjectCreateRightService(
      supabase: h.client,
      userId: () => user,
      tenantId: () => tenant,
      resetOn: [signal.stream],
    );
    h.stubRpc('fn_has_permission', result: true);
    await s.mayCreate('project');
    signal.add(1);
    await Future<void>.delayed(Duration.zero);
    await s.mayCreate('project');
    verifyCalls(2);
    await s.dispose();
    await signal.close();
  });

  group('refusal on create reads as a permission message', () {
    const generic = 'Could not save';
    final text = AccessErrors.deniedActionText();

    test('form-submit 403 ERR_FORBIDDEN', () {
      const e = FunctionException(
        status: 403,
        details: {
          'success': false,
          'error': {'code': 'ERR_FORBIDDEN', 'message': 'no'},
        },
      );
      expect(AccessErrors.actionMessage(e, fallback: generic), text);
    });

    test('direct insert 42501', () {
      const e = PostgrestException(message: 'new row violates', code: '42501');
      expect(AccessErrors.actionMessage(e, fallback: generic), text);
    });

    test('a network error keeps the generic text', () {
      expect(AccessErrors.actionMessage(Exception('x'), fallback: generic),
          generic);
    });
  });
}
