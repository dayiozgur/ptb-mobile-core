import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_core/src/core/storage/last_known.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../helpers/mem_cache.dart';
import '../../helpers/supabase_fakes.dart';
import 'fixflow_test_utils.dart';

/// The maintenance plans of the workspace, read as the web reads them.
void main() {
  late SupabaseHarness h;
  late MemCache cache;
  var now = DateTime.utc(2026, 12, 25, 7);
  const noNetwork = SocketException('gone');
  const refused = PostgrestException(message: 'no', code: '42501');

  Map<String, dynamic> row(String id, Map<String, dynamic> more) => {
        'id': id,
        'name': '[AI-TEST] plan $id',
        'freq': 'week',
        'interval_count': 2,
        'by_weekday': [4, 1, 4],
        'by_monthday': null,
        'start_date': '2026-01-15',
        'end_date': null,
        'start_time': '09:00:00',
        'paused': false,
        'last_error': null,
        ...more,
      };

  setUp(() {
    now = DateTime.utc(2026, 12, 25, 7);
    h = SupabaseHarness();
    cache = MemCache();
    h.stubFrom('fixflow_pm_plans', result: [row('p1', const {})]);
    for (final t in ['items', 'units', 'locations', 'sites', 'form_templates']) {
      h.stubFrom(t, result: [
        {'id': '$t-1', 'name': '[AI-TEST] $t'},
      ]);
    }
    h.stubFrom('staffs', result: [
      {'id': 'staff-1', 'profile_id': 'prof-1', 'name': 'row name'},
      {'id': 'staff-2', 'profile_id': null, 'name': 'row name 2'},
    ]);
    h.stubFrom('profiles', result: [
      {'id': 'prof-1', 'full_name': ' ', 'username': 'ayse', 'email': 'a@b'},
    ]);
    h.stubFrom('maintenances', result: const []);
    h.stubRpc('fn_fixflow_pm_preview', result: ['2026-12-28']);
  });

  FixflowMaintenancePlanService service({String user = 'me'}) =>
      FixflowMaintenancePlanService(
        supabase: h.client,
        session: FixflowSession.fixed(userId: user, tenantId: 't1'),
        lastKnown: LastKnown(cache, now: () => now),
      );

  test('active plans by name, with names and the next date', () async {
    h.stubFrom('fixflow_pm_plans', result: [
      row('p1', {
        'item_id': 'items-1',
        'site_id': 'sites-1',
        'assigned_staff_id': 'staff-1',
      }),
      row('p2', {'site_id': 'sites-1', 'assigned_staff_id': 'staff-2'}),
      row('p3', {'freq': 'year'}), // nobody knows this unit
    ]);
    final answer = await service().list();
    expect(answer.savedAt, isNull);
    expect(hasEq(h, 'fixflow_pm_plans', 'active', true), isTrue);
    expect(callsNamed(h, 'fixflow_pm_plans', 'order').single.first, 'name');

    expect([for (final p in answer.plans) p.id], ['p1', 'p2']);
    final [one, two] = answer.plans;
    // The narrowest target, and the name as the web gives it.
    expect(one.targetName, '[AI-TEST] items');
    expect(one.siteName, '[AI-TEST] sites');
    expect(one.assigneeName, 'ayse');
    expect(two.targetName, '[AI-TEST] sites');
    expect(two.assigneeName, 'row name 2');
    expect(one.nextDates, [DateTime(2026, 12, 28)]);
    expect(one.startTime, '09:00');
    expect(one.weekdays, [1, 4]);
  });

  group('the next dates come from the server', () {
    Future<Map<String, dynamic>> asked(Map<String, dynamic> plan) async {
      h.stubFrom('fixflow_pm_plans', result: [row('p', plan)]);
      await service().list();
      return h.capturedRpcParams('fn_fixflow_pm_preview')!;
    }

    test('a weekly rule', () async {
      expect(await asked(const {'by_monthday': 3}), {
        'p_freq': 'week',
        'p_interval': 2,
        'p_start': '2026-01-15',
        'p_weekdays': [1, 4],
        'p_count': 1,
      });
    });

    test('a monthly rule with an end', () async {
      expect(
          await asked(const {
            'freq': 'month',
            'by_monthday': 31,
            'end_date': '2027-01-31',
          }),
          {
            'p_freq': 'month',
            'p_interval': 2,
            'p_start': '2026-01-15',
            'p_monthday': 31,
            'p_end': '2027-01-31',
            'p_count': 1,
          });
    });

    test('a daily rule sends no day', () async {
      final p = await asked(const {'freq': 'day', 'by_monthday': 3});
      expect(p.keys, isNot(contains('p_weekdays')));
      expect(p.keys, isNot(contains('p_monthday')));
    });

    test('a paused plan is not asked for', () async {
      h.stubFrom('fixflow_pm_plans', result: [row('p', const {'paused': true})]);
      final plan = (await service().list()).plans.single;
      expect(plan.state, FixflowPlanState.paused);
      verifyNever(() => h.client.rpc<dynamic>('fn_fixflow_pm_preview',
          params: any(named: 'params')));
    });
  });

  group('state', () {
    Future<FixflowMaintenancePlan> plan(Map<String, dynamic> more) async {
      h.stubFrom('fixflow_pm_plans', result: [row('p', more)]);
      return (await service().list()).plans.single;
    }

    test('an error beats everything', () async {
      expect((await plan(const {'last_error': 'x', 'paused': true})).state,
          FixflowPlanState.error);
    });

    test('ended = it has an end and no date is left', () async {
      h.stubRpc('fn_fixflow_pm_preview', result: const <dynamic>[]);
      expect((await plan(const {'end_date': '2026-06-30'})).state,
          FixflowPlanState.ended);
      expect((await plan(const {})).state, FixflowPlanState.active);
    });

    test('dates that could not be read are not "ended"', () async {
      h.stubRpc('fn_fixflow_pm_preview', error: refused);
      final p = await plan(const {'end_date': '2027-06-30'});
      expect(p.nextDates, isNull);
      expect(p.state, FixflowPlanState.active);
    });
  });

  group('one plan', () {
    setUp(() {
      h.stubFrom('fixflow_pm_plans', result: row('p1', const {
        'freq': 'month',
        'checklist_template_id': 'form_templates-1',
      }));
      h.stubFrom('maintenances', result: [
        {
          'id': 'm1',
          'code': 'MNT-1',
          'name': '[AI-TEST] job',
          'status': 'scheduled',
          'pm_due_on': '2026-12-20',
        },
      ]);
    });

    test('with eight dates and its jobs', () async {
      final answer = (await service().read('p1'))!;
      expect(h.capturedRpcParams('fn_fixflow_pm_preview')!['p_count'], 8);
      expect(answer.plan.checklistName, '[AI-TEST] form_templates');
      // No day was chosen: the day of the start date.
      expect(answer.plan.monthday, 15);
      expect(answer.jobs!.single.id, 'm1');
      expect(answer.jobs!.single.on, DateTime(2026, 12, 20));
      expect(hasEq(h, 'maintenances', 'pm_plan_id', 'p1'), isTrue);
      expect(hasEq(h, 'maintenances', 'active', true), isTrue);
    });

    test('that is not there', () async {
      h.stubFrom('fixflow_pm_plans', result: null);
      expect(await service().read('p9'), isNull);
    });

    test('jobs that could not be read are not "none"', () async {
      h.stubFrom('maintenances', error: refused);
      expect((await service().read('p1'))!.jobs, isNull);
    });
  });

  group('without a connection', () {
    void unplug() {
      h.stubFrom('fixflow_pm_plans', error: noNetwork);
      now = now.add(const Duration(hours: 5));
    }

    test('the last answer, with the time it was read', () async {
      await service().list();
      unplug();
      final answer = await service().list();
      expect(answer.savedAt, DateTime.utc(2026, 12, 25, 7));
      expect(answer.plans.single.nextDates, [DateTime(2026, 12, 28)]);
    });

    test('never that of another person', () async {
      await service().list();
      unplug();
      await expectLater(
          service(user: 'other').list(), throwsA(isA<SocketException>()));
    });

    test('half an answer does not replace a whole one', () async {
      await service().list();
      h.stubRpc('fn_fixflow_pm_preview', error: noNetwork);
      now = now.add(const Duration(hours: 5));
      final answer = await service().list();
      expect(answer.savedAt, DateTime.utc(2026, 12, 25, 7));
      expect(answer.plans.single.nextDates, isNotNull);
    });

    test('a refusal is not a lost connection', () async {
      await service().list();
      h.stubFrom('fixflow_pm_plans', error: refused);
      await expectLater(service().list(), throwsA(isA<PostgrestException>()));
    });
  });
}
