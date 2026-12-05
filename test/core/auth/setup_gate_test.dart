import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _FakeBackend implements SetupGateBackend {
  _FakeBackend(this.result, {this.throws = false});
  bool? result;
  bool throws;
  int calls = 0;

  @override
  Future<bool?> onboardingCompleted(String tenantId) async {
    calls++;
    if (throws) throw Exception('boom');
    return result;
  }
}

void main() {
  const tenant = '00000000-0000-4000-8000-000000000001';

  group('SetupGate.mustWait', () {
    test('only non-admin, non-customer members of an unfinished tenant wait', () {
      expect(SetupGate.mustWait(role: CoarseRoles.user, completed: false), isTrue);
      expect(SetupGate.mustWait(role: CoarseRoles.manager, completed: false), isTrue);
      expect(SetupGate.mustWait(role: CoarseRoles.admin, completed: false), isFalse);
      expect(SetupGate.mustWait(role: CoarseRoles.customer, completed: false), isFalse);
      expect(SetupGate.mustWait(role: CoarseRoles.user, completed: true), isFalse);
      // unknown state fails open
      expect(SetupGate.mustWait(role: CoarseRoles.user, completed: null), isFalse);
      expect(SetupGate.mustWait(role: null, completed: false), isFalse);
    });
  });

  group('SetupGate.redirectFor', () {
    setUp(() => SetupGate.instance.clear());

    test('unfinished tenant → waiting screen, then back to /main when done', () async {
      final backend = _FakeBackend(false);
      SetupGate.instance.backend = backend;

      // first ask: state unknown → fail-open, background read starts
      expect(
        SetupGate.instance.redirectFor(loc: '/main', role: CoarseRoles.user, tenantId: tenant),
        isNull,
      );
      await SetupGate.instance.evaluate(tenant);
      expect(
        SetupGate.instance.redirectFor(loc: '/main', role: CoarseRoles.user, tenantId: tenant),
        SetupGate.waitingPath,
      );
      expect(
        SetupGate.instance.redirectFor(
            loc: SetupGate.waitingPath, role: CoarseRoles.user, tenantId: tenant),
        isNull,
      );

      backend.result = true;
      await SetupGate.instance.evaluate(tenant);
      expect(
        SetupGate.instance.redirectFor(
            loc: SetupGate.waitingPath, role: CoarseRoles.user, tenantId: tenant),
        '/main',
      );
    });

    test('administrator is never held back; waiting route bounces to /main', () async {
      SetupGate.instance.backend = _FakeBackend(false);
      await SetupGate.instance.evaluate(tenant);
      expect(
        SetupGate.instance.redirectFor(loc: '/main', role: CoarseRoles.admin, tenantId: tenant),
        isNull,
      );
      expect(
        SetupGate.instance.redirectFor(
            loc: SetupGate.waitingPath, role: CoarseRoles.admin, tenantId: tenant),
        '/main',
      );
    });

    test('lookup error fails open', () async {
      SetupGate.instance.backend = _FakeBackend(null, throws: true);
      await SetupGate.instance.evaluate(tenant);
      expect(
        SetupGate.instance.redirectFor(loc: '/main', role: CoarseRoles.user, tenantId: tenant),
        isNull,
      );
    });

    test('no tenant yet → no redirect', () {
      expect(
        SetupGate.instance.redirectFor(loc: '/main', role: CoarseRoles.user, tenantId: null),
        isNull,
      );
    });
  });
}
