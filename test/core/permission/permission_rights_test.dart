import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/menu_shell_harness.dart';

/// Role and permission codes of the signed-in person: read from the rbac_*
/// tables as the web does, kept per person, tenant and organisation.
void main() {
  late MenuShell shell;
  late PermissionService service;

  setUp(() {
    shell = MenuShell()..server.stubCurrentUser(id: 'u-1');
    service = shell.permissions;
  });

  /// The filters of the last question to [table], as `name(column, value)`.
  List<String> asked(String table) => [
        for (final call in shell.server.queryByTable[table]!.calls)
          '${RegExp(r'"(\w+)"').firstMatch('${call.memberName}')![1]}'
              '${call.positionalArguments}',
      ];

  void grants(List<(String, bool)> roles) =>
      shell.server.stubFrom('rbac_user_roles', result: <Map<String, dynamic>>[
        for (final (id, active) in roles)
          {
            'role_id': id,
            'role': {'active': active},
          },
      ]);

  group('the codes', () {
    test('are those of the roles granted here, asked like the web', () async {
      shell.serve(role: 'ROLE_USER', codes: {'iot.view', 'crm.view'});
      grants([('r-1', true), ('r-off', false), ('r-2', true)]);
      final rights = await service.getRights();
      expect(rights.coarseRole, 'ROLE_USER');
      expect(rights.codes, {'iot.view', 'crm.view'});
      expect(
          asked('rbac_user_roles'),
          containsAll([
            'eq[profile_id, u-1]',
            'eq[active, true]',
            'or[organization_id.is.null,organization_id.eq.org-1]',
          ]));
      expect(
          asked('rbac_role_permissions'),
          containsAll([
            'inFilter[role_id, [r-1, r-2]]',
            'eq[active, true]',
            'eq[granted, true]',
          ]));
    });

    test('without an organisation: the tenant-wide grants only', () async {
      shell
        ..serve(role: 'ROLE_USER', codes: {'iot.view'})
        ..organizationId = null;
      await service.getRights();
      expect(asked('rbac_user_roles'), contains('isFilter[organization_id, null]'));
      expect(asked('rbac_user_roles').where((c) => c.startsWith('or[')), isEmpty);
    });

    test('a role that is switched off gives nothing', () async {
      shell.serve(role: 'ROLE_USER', codes: {'iot.view'});
      grants([('r-off', false)]);
      expect((await service.getRights()).codes, isEmpty);
    });

    test('are not known without a sign-in or without an answer', () async {
      shell.goOffline();
      expect((await service.getRights()), (coarseRole: null, codes: null));
      shell
        ..serve(role: 'ROLE_USER', codes: {'iot.view'})
        ..server.stubCurrentUser(id: null);
      expect((await service.getRights()), (coarseRole: null, codes: null));
    });

    test('an answer of the grants without the codes is no answer', () async {
      shell
        ..serve(role: 'ROLE_USER', codes: {'iot.view'})
        ..goOffline(['rbac_role_permissions']);
      expect((await service.getRights()).codes, isNull);
    });
  });

  group('kept codes', () {
    setUp(() async {
      shell.serve(role: 'ROLE_USER', codes: {'iot.view'});
      await service.getRights();
    });

    test('serve for a minute, then the server is asked', () async {
      shell.serve(codes: {'crm.view'});
      shell.now = shell.now.add(const Duration(seconds: 59));
      expect((await service.getRights()).codes, {'iot.view'});
      shell.now = shell.now.add(const Duration(seconds: 1));
      expect((await service.getRights()).codes, {'crm.view'});
    });

    test('are renewed at once when asked for', () async {
      shell.serve(role: 'ROLE_MANAGER', codes: {'crm.view'});
      expect(await service.getRights(forceRefresh: true),
          isA<PersonRights>()
              .having((r) => r.coarseRole, 'role', 'ROLE_MANAGER')
              .having((r) => r.codes, 'codes', {'crm.view'}));
    });

    test('a clock set back does not keep them fresh', () async {
      shell
        ..serve(codes: {'crm.view'})
        ..now = shell.now.subtract(const Duration(days: 1));
      expect((await service.getRights()).codes, {'crm.view'});
    });

    test('are the last known ones without network, days later', () async {
      shell
        ..goOffline()
        ..now = shell.now.add(const Duration(days: 3));
      for (final force in [false, true]) {
        final rights = await service.getRights(forceRefresh: force);
        expect(rights.coarseRole, 'ROLE_USER');
        expect(rights.codes, {'iot.view'});
      }
    });

    test('never answer for another tenant, organisation or person', () async {
      shell.goOffline();
      shell.tenantId = 'tenant-b';
      expect(await service.getRights(), (coarseRole: null, codes: null));
      shell
        ..tenantId = 'tenant-a'
        ..organizationId = 'org-2';
      expect((await service.getRights()).codes, isNull);
      shell
        ..organizationId = 'org-1'
        ..server.stubCurrentUser(id: 'u-2');
      expect(await service.getRights(), (coarseRole: null, codes: null));
      shell.server.stubCurrentUser(id: 'u-1');
      expect((await service.getRights()).codes, {'iot.view'});
    });

    test('of another tenant are not used under the same role either', () async {
      shell
        ..goOffline(['rbac_user_roles', 'rbac_role_permissions'])
        ..tenantId = 'tenant-b';
      expect(await service.getRights(), (coarseRole: 'ROLE_USER', codes: null));
    });

    test('of an earlier role are not used: asked again, else unknown',
        () async {
      shell
        ..serve(role: 'ROLE_MANAGER', codes: {'crm.view'})
        ..now = shell.now.add(const Duration(seconds: 30));
      await service.getCoarseRole(forceRefresh: true); // the role changed
      expect((await service.getRights()).codes, {'crm.view'});

      shell.serve(role: 'ROLE_USER');
      await service.getCoarseRole(forceRefresh: true);
      shell.goOffline();
      expect((await service.getRights()).codes, isNull);
    });
  });

  group('hasPermission', () {
    test('answers from the codes, not from the role', () async {
      shell.serve(role: 'ROLE_ADMIN', codes: {'iot.view'});
      expect(await service.hasPermission(permission: 'iot.view'), isTrue);
      expect(await service.hasPermission(permission: 'admin.users'), isFalse);
      expect(
          await service
              .hasAnyPermission(permissions: ['admin.users', 'iot.view']),
          isTrue);
      expect(
          await service
              .hasAllPermissions(permissions: ['admin.users', 'iot.view']),
          isFalse);
      expect(await service.hasAllPermissions(permissions: ['iot.view']), isTrue);
    });

    test('a user with a role of the tenant may what this role gives', () async {
      shell.serve(role: 'ROLE_USER', codes: {'hr.payroll.manage'});
      expect(
          await service.hasPermission(
              userId: 'u-1', tenantId: 'tenant-a', permission: 'hr.payroll.manage'),
          isTrue);
    });

    test('is no while the codes are not known', () async {
      shell
        ..serve(role: 'ROLE_ADMIN')
        ..goOffline(['rbac_user_roles', 'rbac_role_permissions']);
      expect(await service.hasPermission(permission: 'iot.view'), isFalse);
      expect(await service.hasAllPermissions(permissions: const []), isFalse);
    });

    test('another person: their own grants, never the kept ones', () async {
      shell.serve(role: 'ROLE_USER', codes: {'iot.view'});
      await service.getRights();
      shell.serve(codes: {'crm.view'});
      expect(
          await service.hasPermission(userId: 'u-2', permission: 'iot.view'),
          isFalse);
      expect(asked('rbac_user_roles'), contains('eq[profile_id, u-2]'));
      expect(
          await service.hasPermission(userId: 'u-2', permission: 'crm.view'),
          isTrue);
    });
  });

  group('the coarse role', () {
    test('is kept 15 minutes, and without network the last known', () async {
      shell.serve(role: 'ROLE_MANAGER');
      expect(await service.getCoarseRole(), 'ROLE_MANAGER');
      shell.serve(role: 'ROLE_USER');
      shell.now = shell.now.add(const Duration(minutes: 14));
      expect(await service.getCoarseRole(), 'ROLE_MANAGER');
      shell.goOffline();
      shell.now = shell.now.add(const Duration(days: 1));
      expect(await service.getCoarseRole(), 'ROLE_MANAGER');
      shell.serve(role: 'ROLE_USER');
      expect(await service.getCoarseRole(), 'ROLE_USER');
    });

    test('invalidateRoleCache forgets it', () async {
      shell.serve(role: 'ROLE_MANAGER');
      await service.getCoarseRole();
      await service.invalidateRoleCache();
      shell.goOffline();
      expect(await service.getCoarseRole(), isNull);
    });

    test('of another person is asked by id', () async {
      shell.server.stubRpc('fn_coarse_role_of', result: 'ROLE_CUSTOMER');
      expect(await service.getCoarseRole(profileId: 'u-2'), 'ROLE_CUSTOMER');
      expect(shell.server.capturedRpcParams('fn_coarse_role_of'),
          {'p_profile': 'u-2'});
      verifyNever(
          () => shell.server.client.rpc<dynamic>('fn_my_coarse_role'));
    });
  });
}
