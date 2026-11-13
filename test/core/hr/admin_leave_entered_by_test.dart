import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/supabase_fakes.dart';

class _MockTenantService extends Mock implements TenantService {}

/// Leave entered on behalf (`leave_requests.entered_by`, set only by
/// `fn_leave_request_on_behalf`) is shown on the admin list.
void main() {
  late SupabaseHarness h;
  late AdminLeaveService svc;

  setUp(() {
    h = SupabaseHarness();
    final tenant = _MockTenantService();
    when(() => tenant.currentTenantId).thenReturn('tenant-1');
    GetIt.instance.registerSingleton<TenantService>(tenant);
    svc = AdminLeaveService(supabase: h.client);
  });

  tearDown(() => GetIt.instance.reset());

  test('reads entered_by and resolves the name from profiles', () async {
    h.stubFrom('leave_requests', result: [
      {'id': 'l-1', 'status': 'pending', 'entered_by': 'p-mgr'},
      {'id': 'l-2', 'status': 'pending', 'entered_by': null},
    ]);
    h.stubFrom('profiles', result: [
      {
        'id': 'p-mgr',
        'full_name': null,
        'first_name': 'Ayşe',
        'last_name': 'K'
      },
    ]);

    final rows = await svc.allLeaveRequests();

    final select = h.queryByTable['leave_requests']!.calls
        .firstWhere((c) => c.memberName == #select)
        .positionalArguments
        .first as String;
    expect(select, endsWith(',entered_by'));
    expect(rows[0].isOnBehalf, isTrue);
    expect(rows[0].enteredByName, 'Ayşe K');
    expect(rows[1].isOnBehalf, isFalse);
    expect(rows[1].enteredByName, isNull);
  });

  test('an unreadable profile keeps the row (name null → "a manager")',
      () async {
    h.stubFrom('leave_requests', result: [
      {'id': 'l-1', 'status': 'approved', 'entered_by': 'p-mgr'},
    ]);
    h.stubFrom('profiles', error: Exception('denied'));
    final rows = await svc.allLeaveRequests();
    expect(rows.single.isOnBehalf, isTrue);
    expect(rows.single.enteredByName, isNull);
  });

  test('a database without the column (42703) is read as before', () async {
    var call = 0;
    when(() => h.client.from('leave_requests')).thenAnswer((_) {
      call++;
      return call == 1
          ? FakeQueryBuilder(
              error: const PostgrestException(
                  message: 'column leave_requests.entered_by does not exist',
                  code: '42703'))
          : FakeQueryBuilder(result: [
              {'id': 'l-1', 'status': 'pending'}
            ]);
    });
    final rows = await svc.allLeaveRequests();
    expect(rows.single.id, 'l-1');
    expect(rows.single.isOnBehalf, isFalse);
    await svc.allLeaveRequests();
    expect(call, 3, reason: 'the column is not probed again');
  });
}
