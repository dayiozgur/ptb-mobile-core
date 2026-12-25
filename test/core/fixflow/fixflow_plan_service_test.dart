import 'dart:io';

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_core/src/core/storage/last_known.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/mem_cache.dart';
import '../../helpers/supabase_fakes.dart';
import 'fixflow_test_utils.dart';

/// "My plan": what a technician has to do, from the source of the planning
/// board of the web. Test data is tagged `[AI-TEST]`.
void main() {
  late SupabaseHarness h;
  late MemCache cache;
  // 25 December, 10:00 in Istanbul (07:00 UTC).
  var now = DateTime.utc(2026, 12, 25, 7);

  setUp(() {
    h = SupabaseHarness();
    cache = MemCache();
    now = DateTime.utc(2026, 12, 25, 7);
    AppClock.setZone('Europe/Istanbul');
    when(() => h.client.rpc<dynamic>('fn_status_final_codes',
        params: any(named: 'params'))).thenAnswer((i) {
      final p = i.namedArguments[#params] as Map;
      return FakeFilterBuilder<dynamic>(
          result: p['p_entity_type'] == 'ticket'
              ? ['closed', 'resolved']
              : ['completed']);
    });
    h.stubFrom('staffs', result: [
      {'id': 'staff-1'},
    ]);
    h.stubFrom('tickets', result: <Map<String, dynamic>>[]);
    h.stubFrom('maintenances', result: <Map<String, dynamic>>[]);
    h.stubFrom('sites', result: <Map<String, dynamic>>[]);
    h.stubFrom('sla_definitions', result: <Map<String, dynamic>>[]);
  });
  tearDown(() => AppClock.setZone(null));

  FixflowPlanService service({String? user = 'me', String tenant = 't1'}) =>
      FixflowPlanService(
        supabase: h.client,
        session: FixflowSession.fixed(userId: user, tenantId: tenant),
        lastKnown: LastKnown(cache, now: () => now),
        clock: () => now,
      );

  Map<String, dynamic> ticket(String id,
          {String status = 'assigned',
          String? start,
          String? end,
          String? due,
          String created = '2026-12-24T07:00:00Z',
          String priority = 'high',
          String? site}) =>
      {
        'id': id,
        'code': id.toUpperCase(),
        'subject': '[AI-TEST] $id',
        'status': status,
        'priorities': {'code': priority, 'name': priority},
        'scheduled_start': start,
        'scheduled_end': end,
        'due_date': due,
        'created_at': created,
        'site_id': site,
      };
  Map<String, dynamic> maintenance(String id,
          {String status = 'scheduled',
          String? at,
          String? due,
          String? site}) =>
      {
        'id': id,
        'code': id.toUpperCase(),
        'name': '[AI-TEST] $id',
        'status': status,
        'priority': 'HIGH',
        'scheduled_date': at,
        'due_date': due,
        'created_at': '2026-12-01T07:00:00Z',
        'site_id': site,
      };

  void refuse(Object error) =>
      when(() => h.client.rpc<dynamic>('fn_status_final_codes',
              params: any(named: 'params')))
          .thenAnswer((_) => FakeFilterBuilder<dynamic>(error: error));

  group('what is asked', () {
    test('open tickets of my profile, open maintenances of my staff rows',
        () async {
      h.stubFrom('tickets', result: [ticket('a')]);
      h.stubFrom('maintenances', result: [maintenance('m')]);
      final plan = await service().load();
      expect([for (final j in plan.jobs) (j.entityType, j.id)],
          [('ticket', 'a'), ('maintenance', 'm')]);
      expect(hasEq(h, 'tickets', 'assigned_to', 'me'), isTrue);
      expect(hasEq(h, 'staffs', 'profile_id', 'me'), isTrue);
      expect(hasEq(h, 'staffs', 'active', true), isTrue);
      expect(callsNamed(h, 'maintenances', 'inFilter').single,
          ['assigned_staff_id', ['staff-1']]);
      for (final t in ['tickets', 'maintenances']) {
        expect(hasEq(h, t, 'active', true), isTrue);
        expect(hasEq(h, t, 'tenant_id', 't1'), isTrue);
        expect(callsNamed(h, t, 'limit').single, [500]);
      }
      // What is closed is the server's word, one list per type.
      expect(callsNamed(h, 'tickets', 'not').single,
          ['status', 'in', '(closed,resolved)']);
      expect(callsNamed(h, 'maintenances', 'not').single,
          ['status', 'in', '(completed)']);
      expect(plan.savedAt, isNull);
    });

    test('a person without a staff row has tickets only', () async {
      h.stubFrom('staffs', result: <Map<String, dynamic>>[]);
      h.stubFrom('tickets', result: [ticket('a')]);
      final plan = await service().load();
      expect(plan.jobs.single.id, 'a');
      expect(h.queryByTable.containsKey('maintenances'), isFalse,
          reason: 'an empty list of people must not mean everybody');
    });

    test('the place of a job comes from its site', () async {
      h.stubFrom('tickets', result: [ticket('a', site: 's1')]);
      h.stubFrom('maintenances', result: [maintenance('m', site: 's1')]);
      h.stubFrom('sites', result: [
        {
          'id': 's1',
          'name': 'Store 7',
          'address': 'Bank St 1, Izmir',
          'city': 'Izmir',
          'country': 'Turkey',
          'latitude': 38.4,
          'longitude': 27.1,
          'contact_name': 'Ada',
          'contact_phone': '+90 555 000 00 01',
        },
      ]);
      final plan = await service().load();
      expect([for (final j in plan.jobs) j.siteName], ['Store 7', 'Store 7']);
      final p = plan.places['s1']!;
      expect(p.address, 'Bank St 1, Izmir, Turkey');
      expect(p.dialNumber, '+905550000001');
    });

    test('sites or SLA rows that may not be read: the plan without them',
        () async {
      h.stubFrom('tickets', result: [ticket('a', site: 's1')]);
      const refused = PostgrestException(message: 'no', code: '42501');
      h.stubFrom('sites', error: refused);
      h.stubFrom('sla_definitions', error: refused);
      final plan = await service().load();
      expect(plan.jobs.single.siteName, isNull);
      expect(plan.slaOf(plan.jobs.single, now), isNull);
    });
  });

  group('without a connection', () {
    const gone = SocketException('no route');

    test('the last answer, with the time it was read', () async {
      h.stubFrom('tickets', result: [ticket('a', site: 's1')]);
      h.stubFrom('sites', result: [
        {'id': 's1', 'name': 'Store 7'},
      ]);
      await service().load();
      final read = now;
      now = now.add(const Duration(hours: 5));
      refuse(gone);
      final plan = await service().load();
      expect(plan.jobs.single.siteName, 'Store 7');
      expect(plan.savedAt, read);
    });

    test('a connection lost half way is not kept as the whole plan', () async {
      h.stubFrom('tickets', result: [ticket('a', site: 's1')]);
      h.stubFrom('sites', result: [
        {'id': 's1', 'name': 'Store 7'},
      ]);
      await service().load();
      h.stubFrom('tickets', result: [ticket('b', site: 's1')]);
      h.stubFrom('sites', error: gone);
      final plan = await service().load();
      expect(plan.jobs.single.id, 'a');
      expect(plan.savedAt, isNotNull);
    });

    test('nothing kept: the error, not an empty day', () async {
      refuse(gone);
      await expectLater(service().load(), throwsA(isA<SocketException>()));
    });

    test('somebody else on this phone, or another workspace, sees nothing',
        () async {
      h.stubFrom('tickets', result: [ticket('a')]);
      await service().load();
      refuse(gone);
      await expectLater(
          service(user: 'you').load(), throwsA(isA<SocketException>()));
      await expectLater(
          service(tenant: 't2').load(), throwsA(isA<SocketException>()));
    });

    test('a refusal of the server is said, the old plan is not shown instead',
        () async {
      await service().load();
      refuse(const PostgrestException(message: 'denied', code: '42501'));
      await expectLater(
          service().load(), throwsA(isA<PostgrestException>()));
    });
  });

  group('order', () {
    Future<List<(FixflowJobGroup, String)>> groups() async => [
          for (final (g, jobs) in (await service().load()).groupsAt(now))
            (g, jobs.map((j) => j.id).join(' ')),
        ];

    test('running, late, today by hour, then the rest', () async {
      h.stubFrom('tickets', result: [
        ticket('undated'),
        ticket('tomorrow', start: '2026-12-26T06:00:00Z'),
        ticket('at-14', start: '2026-12-25T11:00:00Z'),
        ticket('due-tonight', due: '2026-12-25T17:00:00Z'),
        ticket('at-11', start: '2026-12-25T08:00:00Z'),
        ticket('overdue', due: '2026-12-25T06:59:00Z'),
        ticket('since-monday',
            start: '2026-12-21T08:00:00Z', due: '2026-12-31T08:00:00Z'),
        ticket('running',
            status: 'in_progress', due: '2026-12-01T08:00:00Z'),
      ]);
      h.stubFrom('maintenances', result: [
        maintenance('m-at-13', at: '2026-12-25T10:00:00Z'),
        maintenance('m-next-week', at: '2026-12-29T10:00:00Z'),
      ]);
      expect(await groups(), [
        (FixflowJobGroup.running, 'running'),
        (FixflowJobGroup.late, 'overdue since-monday'),
        (FixflowJobGroup.today, 'at-11 m-at-13 at-14 due-tonight'),
        (FixflowJobGroup.later, 'tomorrow m-next-week undated'),
      ]);
    });

    test('a start this morning is still today', () async {
      h.stubFrom('tickets',
          result: [ticket('at-8', start: '2026-12-25T05:00:00Z')]);
      expect(await groups(), [
        (FixflowJobGroup.today, 'at-8'),
      ]);
    });

    test('the day is that of the workspace', () async {
      // 26 December 01:00 in Istanbul, still the 25th in London.
      h.stubFrom('tickets',
          result: [ticket('night', start: '2026-12-25T22:00:00Z')]);
      expect((await groups()).single.$1, FixflowJobGroup.later);
      AppClock.setZone('Europe/London');
      expect((await groups()).single.$1, FixflowJobGroup.today);
    });

    test('after midnight in the workspace the new day has begun', () async {
      now = DateTime.utc(2026, 12, 25, 22, 30); // 26 December 01:30
      h.stubFrom('tickets', result: [
        ticket('at-9', start: '2026-12-26T06:00:00Z'),
        ticket('yesterday', start: '2026-12-25T08:00:00Z'),
      ]);
      expect(await groups(), [
        (FixflowJobGroup.late, 'yesterday'),
        (FixflowJobGroup.today, 'at-9'),
      ]);
    });
  });

  group('SLA', () {
    Map<String, dynamic> sla(num hours,
            {String type = 'ticket', String tenant = 't1'}) =>
        {
          'id': '$type-$hours',
          'tenant_id': tenant,
          'entity_type': type,
          'priority_code': 'high',
          'resolution_time_hours': hours,
          'business_hours_only': false,
          'active': true,
          'created_at': '2026-01-01T00:00:00Z',
        };

    test('what is left; a broken one is late', () async {
      h.stubFrom('tickets', result: [
        ticket('fresh', created: '2026-12-25T06:00:00Z'),
        ticket('old', created: '2026-12-24T07:00:00Z'),
      ]);
      h.stubFrom('sla_definitions',
          result: [sla(4), sla(100, tenant: kSlaSystemTenantId)]);
      final plan = await service().load();
      final left = {
        for (final j in plan.jobs) j.id: plan.slaOf(j, now)!.remainingHours,
      };
      expect(left, {'fresh': 3, 'old': -20});
      expect([for (final (g, jobs) in plan.groupsAt(now)) (g, jobs.single.id)],
          [(FixflowJobGroup.late, 'old'), (FixflowJobGroup.later, 'fresh')]);
    });

    test('a maintenance counts from its planned time, not before it', () async {
      h.stubFrom('maintenances', result: [
        maintenance('begun', at: '2026-12-25T06:00:00Z'),
        maintenance('tomorrow', at: '2026-12-26T06:00:00Z'),
      ]);
      h.stubFrom('sla_definitions',
          result: [sla(8, type: 'maintenance'), sla(1)]);
      final plan = await service().load();
      expect(
          [for (final j in plan.jobs) plan.slaOf(j, now)?.remainingHours],
          [7, null]);
    });

    test('time runs on while the phone has no connection', () async {
      h.stubFrom('tickets',
          result: [ticket('a', created: '2026-12-25T06:00:00Z')]);
      h.stubFrom('sla_definitions', result: [sla(4)]);
      await service().load();
      refuse(const SocketException('gone'));
      now = now.add(const Duration(hours: 2));
      final plan = await service().load();
      expect(plan.slaOf(plan.jobs.single, now)!.remainingHours, 1);
    });
  });

  group('place', () {
    FixflowPlace place(Map<String, dynamic> r) =>
        FixflowPlace.fromJson({'id': 's', ...r});

    test('a site nobody has placed is not in the Atlantic', () {
      final p = place({'latitude': 0, 'longitude': 0, 'address': 'Main St 1'});
      expect(p.latitude, isNull);
      expect(p.mapUri.toString(), contains('Main'));
      expect(place(const {}).mapUri, isNull);
    });

    test('the map app of the phone, by point or by address', () {
      Uri? at(TargetPlatform platform, {double? lat, String? query}) =>
          MapLink.to(
              latitude: lat,
              longitude: lat == null ? null : 27.1,
              query: query,
              label: 'Store 7 & Co',
              platform: platform);
      expect(at(TargetPlatform.android, lat: 38.4)?.toString(),
          'geo:38.4,27.1?q=38.4%2C27.1');
      expect(at(TargetPlatform.android, query: 'Bank St 1, İzmir')?.toString(),
          'geo:0,0?q=Bank+St+1%2C+%C4%B0zmir');
      expect(at(TargetPlatform.iOS, lat: 38.4)?.queryParameters,
          {'ll': '38.4,27.1', 'q': 'Store 7 & Co'});
      expect(at(TargetPlatform.iOS, query: 'Bank St 1')?.queryParameters,
          {'q': 'Bank St 1'});
    });

    test('a number that can be dialled', () {
      expect(PhoneLink.dialable('+90 (555) 000-00.01'), '+905550000001');
      expect(PhoneLink.dialable('0090 555 000 00 01'), '+905550000001');
      expect(PhoneLink.dialable('0555 000 00 01'), '05550000001');
      for (final none in [null, '', 'reception', '12', 'a@example.com']) {
        expect(PhoneLink.dialable(none), isNull, reason: '$none');
      }
    });
  });

  test('no answer of the server, or an answer', () {
    expect(isConnectionError(const SocketException('x')), isTrue);
    expect(isConnectionError(const PostgrestException(message: '', code: '503')),
        isTrue);
    expect(isConnectionError(const FunctionException(status: 504)), isTrue);
    expect(isConnectionError(const FunctionException(status: 409)), isFalse);
    expect(
        isConnectionError(const PostgrestException(message: '', code: '42501')),
        isFalse);
    expect(isConnectionError(StateError('x')), isFalse);
  });
}
