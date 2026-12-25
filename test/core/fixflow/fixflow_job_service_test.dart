import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_core/src/core/storage/last_known.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../helpers/mem_cache.dart';
import '../../helpers/supabase_fakes.dart';
import 'fixflow_test_utils.dart';

class _MockTickets extends Mock implements FixflowTicketService {}

class _MockPlan extends Mock implements FixflowPlanService {}

/// One job, its place and its contact — also without a connection.
void main() {
  late SupabaseHarness h;
  late MemCache cache;
  late _MockTickets tickets;
  late _MockPlan plan;
  var now = DateTime.utc(2026, 12, 25, 7);
  const noNetwork = SocketException('gone');

  setUp(() {
    now = DateTime.utc(2026, 12, 25, 7);
    h = SupabaseHarness();
    cache = MemCache();
    tickets = _MockTickets();
    plan = _MockPlan();
    FixflowServices.override(tickets: tickets, plan: plan);
    when(() => plan.lastKnown()).thenAnswer((_) async => null);
    when(() => tickets.cachedTicket(any())).thenAnswer((_) async => null);
    h.stubFrom('staffs', result: [
      {'id': 'staff-1'},
      {'id': 'staff-2'},
    ]);
    h.stubFrom('maintenances', result: {
      'id': 'm1',
      'code': 'MNT-1',
      'name': '[AI-TEST] filter',
      'status': 'scheduled',
      'site_id': 's1',
      'assigned_staff_id': 'staff-2',
      'metadata': {'checklist_template_id': 'form-1'},
    });
    h.stubFrom('sites', result: {
      'id': 's1',
      'name': '[AI-TEST] store',
      'city': 'Izmir',
      'contact_phone': '+90 532 000 00 00',
    });
  });
  tearDown(FixflowServices.reset);

  FixflowJobService service({String user = 'me'}) => FixflowJobService(
        supabase: h.client,
        session: FixflowSession.fixed(userId: user, tenantId: 't1'),
        lastKnown: LastKnown(cache, now: () => now),
        clock: () => now,
      );

  FixflowPlan aPlan() => FixflowPlan(
        jobs: const [
          FixflowJob(
              entityType: 'maintenance',
              id: 'm1',
              title: '[AI-TEST] from the plan',
              status: 'scheduled'),
          FixflowJob(
              entityType: 'ticket',
              id: 'tk1',
              code: 'TKT-1',
              title: '[AI-TEST] ticket of the plan',
              status: 'assigned'),
        ],
        places: const {
          's1': FixflowPlace(id: 's1', name: '[AI-TEST] store of the plan'),
        },
        slaDefinitions: const [],
        tenantId: 't1',
        savedAt: now.subtract(const Duration(hours: 5)),
      );

  group('a maintenance', () {
    test('is mine when any of my staff rows does it', () async {
      final d = (await service().read('maintenance', 'm1'))!;
      expect(d.job.title, '[AI-TEST] filter');
      expect(d.maintenance!.checklistTemplateId, 'form-1');
      expect(d.isMine, isTrue);
      expect(d.savedAt, isNull);
      expect(hasEq(h, 'maintenances', 'id', 'm1'), isTrue);
      expect(hasEq(h, 'maintenances', 'active', true), isTrue);
      expect(hasEq(h, 'staffs', 'profile_id', 'me'), isTrue);

      h.stubFrom('staffs', result: [
        {'id': 'staff-9'},
      ]);
      expect((await service().read('maintenance', 'm1'))!.isMine, isFalse);
    });

    test('that is not there is not an error', () async {
      h.stubFrom('maintenances', result: null);
      expect(await service().read('maintenance', 'm1'), isNull);
    });

    test('without a connection: as it was read last, with its age', () async {
      await service().read('maintenance', 'm1');
      now = now.add(const Duration(hours: 3));
      h.stubFrom('maintenances', error: noNetwork);
      final d = (await service().read('maintenance', 'm1'))!;
      expect(d.maintenance!.code, 'MNT-1');
      expect(d.isMine, isTrue);
      expect(d.savedAt, DateTime.utc(2026, 12, 25, 7));
      // Not for the next person on this phone.
      await expectLater(service(user: 'you').read('maintenance', 'm1'),
          throwsA(isA<SocketException>()));
    });

    test('never opened on this phone: the row of the plan', () async {
      h.stubFrom('maintenances', error: noNetwork);
      when(() => plan.lastKnown()).thenAnswer((_) async => aPlan());
      final d = (await service().read('maintenance', 'm1'))!;
      expect(d.job.title, '[AI-TEST] from the plan');
      expect(d.isMine, isTrue);
      expect(d.savedAt, now.subtract(const Duration(hours: 5)));
      await expectLater(service().read('maintenance', 'other'),
          throwsA(isA<SocketException>()));
    });

    test('a refusal is a refusal, not an old answer', () async {
      await service().read('maintenance', 'm1');
      when(() => plan.lastKnown()).thenAnswer((_) async => aPlan());
      h.stubFrom('maintenances',
          error: const PostgrestException(message: 'denied', code: '42501'));
      await expectLater(service().read('maintenance', 'm1'),
          throwsA(isA<PostgrestException>()));
    });
  });

  group('a ticket', () {
    test('is mine when it is assigned to me', () async {
      when(() => tickets.getTicket('tk1')).thenAnswer((_) async =>
          const FixflowTicket(
              id: 'tk1', subject: 's', status: 'open', assignedTo: 'me'));
      expect((await service().read('ticket', 'tk1'))!.isMine, isTrue);
      expect(
          (await service(user: 'you').read('ticket', 'tk1'))!.isMine, isFalse);
    });

    test('the copy of the ticket before the row of the plan', () async {
      when(() => tickets.getTicket(any())).thenThrow(noNetwork);
      when(() => plan.lastKnown()).thenAnswer((_) async => aPlan());
      final row = (await service().read('ticket', 'TKT-1'))!;
      expect(row.job.title, '[AI-TEST] ticket of the plan');
      when(() => tickets.cachedTicket('TKT-1')).thenAnswer((_) async =>
          FixflowCached(
              const FixflowTicket(id: 'tk1', subject: 'kept', status: 'open'),
              now));
      final kept = (await service().read('ticket', 'TKT-1'))!;
      expect(kept.job.title, 'kept');
      expect(kept.savedAt, now);
    });
  });

  group('the place', () {
    test('from the site; without a connection the last one', () async {
      expect(await service().placeOf(null), isNull);
      final p = (await service().placeOf('s1'))!;
      expect(p.dialNumber, '+905320000000');
      h.stubFrom('sites', error: noNetwork);
      expect((await service().placeOf('s1'))!.name, '[AI-TEST] store');
    });

    test('never read: the place the plan knows', () async {
      h.stubFrom('sites', error: noNetwork);
      when(() => plan.lastKnown()).thenAnswer((_) async => aPlan());
      expect((await service().placeOf('s1'))!.name,
          '[AI-TEST] store of the plan');
    });

    test('that cannot be read does not break the page', () async {
      h.stubFrom('sites', error: StateError('x'));
      expect(await service().placeOf('s1'), isNull);
    });
  });
}
