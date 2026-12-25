import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_fixflow/config/router.dart';

/// A portal customer who signs in to this app: the REAL router of the app
/// leads from every address to the one page that says where the portal is.

class _Fake {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Texts extends _Fake implements LocalizationService {
  @override
  String translate(String key, {Map<String, dynamic>? params}) => key;
}

class _Auth extends _Fake implements AuthService {
  @override
  bool get isAuthenticated => true;
}

/// A customer belongs to no organisation, at times to no workspace either.
class _Tenants extends _Fake implements TenantService {
  _Tenants(this.hasTenant);
  @override
  final bool hasTenant;
}

class _Orgs extends _Fake implements OrganizationService {}

class _Roles extends _Fake implements PermissionService {
  @override
  Future<String?> getCoarseRole(
          {String? profileId, bool forceRefresh = false}) async =>
      CoarseRoles.customer;
}

void main() {
  setUp(() async {
    await sl.reset();
    sl
      ..registerSingleton<LocalizationService>(_Texts())
      ..registerSingleton<AuthService>(_Auth())
      ..registerSingleton<OrganizationService>(_Orgs())
      ..registerSingleton<PermissionService>(_Roles());
    sessionCoarseRole.value = null;
  });
  tearDown(() async {
    sessionCoarseRole.value = null;
    await sl.reset();
  });

  // The role is not known at the start: only the home page asked for it, and
  // a customer never got that far.
  for (final (address, hasTenant) in [
    ('/tenant-select', false),
    ('/main', false),
    ('/main', true), // the choice of an organisation, without one
    ('/portal/tickets/7', true),
  ]) {
    testWidgets('$address, workspace: $hasTenant -> the page of the customer',
        (tester) async {
      sl.registerSingleton<TenantService>(_Tenants(hasTenant));
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final router = container.read(routerProvider)..go(address);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.byType(PortalLandingScreen), findsOneWidget);
      // Known by now: no address leads anywhere else.
      for (final other in ['/settings', '/portal/tickets/7']) {
        router.go(other);
        await tester.pumpAndSettle();
        expect(find.byType(PortalLandingScreen), findsOneWidget, reason: other);
      }
    });
  }
}
