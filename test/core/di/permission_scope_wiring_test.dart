import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import '../../helpers/supabase_fakes.dart';

class _Tenants extends Mock implements TenantService {}

class _Orgs extends Mock implements OrganizationService {}

/// The app itself, not a test helper, hands the workspace to the rights: roles
/// given in one organisation count only there, and kept answers carry its name.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(resetServiceLocator);

  test('the rights follow the tenant and the organisation that are open',
      () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await setupServiceLocator(
      supabaseUrl: 'https://example.invalid',
      supabaseAnonKey: 'sb_publishable_test',
      apiBaseUrl: 'https://example.invalid',
      enableLogging: false,
    );
    final server = SupabaseHarness()..stubCurrentUser(id: 'u-1');
    final tenants = _Tenants();
    final orgs = _Orgs();
    registerMock<SupabaseClient>(server.client);
    registerMock<TenantService>(tenants);
    registerMock<OrganizationService>(orgs);

    for (final (tenant, organization) in [
      ('tenant-a', 'org-1'),
      ('tenant-a', 'org-2'),
      ('tenant-b', null),
    ]) {
      when(() => tenants.currentTenantId).thenReturn(tenant);
      when(() => orgs.currentOrganizationId).thenReturn(organization);
      final scope = sl<PermissionService>().scope;
      expect(
        (scope?.profileId, scope?.tenantId, scope?.organizationId),
        ('u-1', tenant, organization),
      );
    }
  });
}
