import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// The same table of cases as the web (`approval-waiting-status.spec.ts`).
/// `own:` / `sys:` = row of the tenant / of the system, `*` = first status.
void main() {
  const cases = <(String, List<String>, String)>[
    ('own pending_approval', ['own:draft*', 'own:submitted', 'own:pending_approval', 'own:approved'], 'pending_approval'),
    ('pending_approval of the system', ['sys:draft*', 'sys:pending_approval', 'sys:approved'], 'pending_approval'),
    ('pending_approval goes before submitted, whoever owns it', ['own:open*', 'own:submitted', 'sys:pending_approval'], 'pending_approval'),
    ('submitted when there is no pending_approval', ['sys:open*', 'sys:submitted', 'sys:approved'], 'submitted'),
    ('neither: the first status of the tenant before the system', ['sys:open*', 'own:new*', 'own:done'], 'new'),
    ('neither: the first status of the system', ['own:done', 'sys:backlog*'], 'backlog'),
    ('no first status', ['own:done'], 'open'),
    ('no statuses', [], 'open'),
  ];

  for (final (name, rows, want) in cases) {
    test(name, () {
      final statuses = [
        for (final r in rows)
          {
            'code': r.substring(4).replaceAll('*', ''),
            'is_initial': r.endsWith('*'),
            'tenant_id': r.startsWith('own:')
                ? 'tenant-1'
                : StatusTransitionRules.systemTenantId,
          },
      ];
      expect(approvalWaitingStatus(statuses, 'tenant-1'), want);
    });
  }
}
