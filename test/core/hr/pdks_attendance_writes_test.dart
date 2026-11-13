import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:latlong2/latlong.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/supabase_fakes.dart';

class _MockTenantService extends Mock implements TenantService {}

class _MockMapService extends Mock implements MapService {}

/// PDKS writes against the server rules of 2026-11-13 (month lock trigger
/// `55000`, generated `worked_minutes`, geo punches only through
/// `fn_pdks_geo_punch`) and the next web release (`fn_pdks_unlock_month`).
void main() {
  late SupabaseHarness h;
  late _MockTenantService tenant;

  setUp(() {
    h = SupabaseHarness();
    tenant = _MockTenantService();
    when(() => tenant.currentTenantId).thenReturn('tenant-1');
    final sl = GetIt.instance;
    sl.registerSingleton<TenantService>(tenant);
  });

  tearDown(() => GetIt.instance.reset());

  /// `client.from(table)` answers with the next result of [results] on each
  /// call (the last one repeats). Every builder is kept in [built].
  List<FakeQueryBuilder> stubSequence(String table, List<Object?> results) {
    final built = <FakeQueryBuilder>[];
    var i = 0;
    when(() => h.client.from(table)).thenAnswer((_) {
      final r = results[i < results.length ? i : results.length - 1];
      i++;
      final qb = r is Exception || r is Error
          ? FakeQueryBuilder(error: r)
          : FakeQueryBuilder(result: r);
      built.add(qb);
      return qb;
    });
    return built;
  }

  Map<String, dynamic>? updatePatch(List<FakeQueryBuilder> built) {
    for (final qb in built) {
      for (final c in qb.calls) {
        if (c.memberName == #update) {
          return (c.positionalArguments.first as Map).cast<String, dynamic>();
        }
      }
    }
    return null;
  }

  group('AdminAttendanceService.reopenPeriod', () {
    late AdminAttendanceService svc;
    setUp(() => svc = AdminAttendanceService(supabase: h.client));

    test('a missing / too short reason makes no call', () async {
      h.stubRpc('fn_pdks_unlock_month', result: {'ok': true});
      expect(await svc.reopenPeriod(2026, 10, reason: '  a '),
          PdksWriteOutcome.reasonRequired);
      verifyNever(
          () => h.client.rpc<dynamic>(any(), params: any(named: 'params')));
    });

    test('calls fn_pdks_unlock_month with year, month and trimmed reason',
        () async {
      h.stubRpc('fn_pdks_unlock_month', result: {'ok': true});
      expect(await svc.reopenPeriod(2026, 10, reason: ' wrong overtime '),
          PdksWriteOutcome.ok);
      expect(h.capturedRpcParams('fn_pdks_unlock_month'), {
        'p_year': 2026,
        'p_month': 10,
        'p_reason': 'wrong overtime',
      });
      verifyNever(() => h.client.from('attendance_locks'));
    });

    test('42501 → denied, P0002 → nothing to reopen; no direct delete',
        () async {
      h.stubRpc('fn_pdks_unlock_month',
          error: const PostgrestException(
              message: 'not_authorised', code: '42501'));
      expect(await svc.reopenPeriod(2026, 10, reason: 'reason'),
          PdksWriteOutcome.denied);
      h.stubRpc('fn_pdks_unlock_month',
          error:
              const PostgrestException(message: 'not_locked', code: 'P0002'));
      expect(await svc.reopenPeriod(2026, 10, reason: 'reason'),
          PdksWriteOutcome.nothingToDo);
      verifyNever(() => h.client.from('attendance_locks'));
    });

    test(
        'function not deployed (PGRST202) → direct delete; 0 rows is not success',
        () async {
      h.stubRpc('fn_pdks_unlock_month',
          error: const PostgrestException(
              message: 'Could not find the function', code: 'PGRST202'));
      h.stubFrom('attendance_locks', result: <Map<String, dynamic>>[]);
      expect(await svc.reopenPeriod(2026, 10, reason: 'reason'),
          PdksWriteOutcome.notChanged);
      final calls = h.queryByTable['attendance_locks']!.calls;
      expect(calls.any((c) => c.memberName == #delete), isTrue);
      expect(calls.any((c) => c.memberName == #select), isTrue,
          reason: 'RETURNING id tells a filtered delete from a real one');

      h.stubFrom('attendance_locks', result: [
        {'id': 'lock-1'}
      ]);
      expect(await svc.reopenPeriod(2026, 10, reason: 'reason'),
          PdksWriteOutcome.ok);
    });
  });

  group('HrEssService.manualPunch', () {
    late HrEssService svc;
    setUp(() {
      h.stubCurrentUser(id: 'user-1');
      h.stubFrom('staffs', result: {'id': 'staff-1'});
      svc = HrEssService(supabase: h.client);
    });

    test('clock-out never sends the generated worked_minutes column', () async {
      final built = stubSequence('attendance_records', [
        {
          'id': 'ar-1',
          'entry_time': '2026-11-13T06:00:00Z',
          'exit_time': null,
          'source': 'manual',
        },
        [
          {'id': 'ar-1'}
        ],
      ]);
      expect(await svc.manualPunch(), ManualPunchResult.clockedOut);
      final patch = updatePatch(built)!;
      expect(patch.containsKey('worked_minutes'), isFalse);
      expect(patch.containsKey('exit_time'), isTrue);
    });

    test('an update that changed 0 rows is notChanged, not clocked out',
        () async {
      stubSequence('attendance_records', [
        {
          'id': 'ar-1',
          'entry_time': '2026-11-13T06:00:00Z',
          'exit_time': null,
          'source': 'manual',
        },
        <Map<String, dynamic>>[],
      ]);
      expect(await svc.manualPunch(), ManualPunchResult.notChanged);
    });

    test(
        'an open mobile_geo punch is closed by fn_pdks_geo_punch(out), not updated',
        () async {
      final map = _MockMapService();
      when(() => map.currentPosition).thenReturn(const LatLng(41.0, 29.0));
      GetIt.instance.registerSingleton<MapService>(map);
      final built = stubSequence('attendance_records', [
        {
          'id': 'ar-geo',
          'entry_time': '2026-11-13T06:00:00Z',
          'exit_time': null,
          'source': 'mobile_geo',
          'geofence_id': 'gf-1',
        },
      ]);
      h.stubRpc('fn_pdks_geo_punch', result: {'ok': true, 'event': 'out'});

      expect(await svc.manualPunch(), ManualPunchResult.clockedOut);
      expect(updatePatch(built), isNull);
      final p = h.capturedRpcParams('fn_pdks_geo_punch')!;
      expect(p['p_event'], 'out');
      expect(p['p_geofence_id'], 'gf-1');

      h.stubRpc('fn_pdks_geo_punch',
          result: {'ok': false, 'error': 'period_locked'});
      expect(await svc.manualPunch(), ManualPunchResult.periodLocked);
      h.stubRpc('fn_pdks_geo_punch',
          result: {'ok': false, 'error': 'out_of_range', 'distance_m': 900});
      expect(await svc.manualPunch(), ManualPunchResult.geoOutOfRange);
    });

    test('open mobile_geo punch without a position asks for one', () async {
      stubSequence('attendance_records', [
        {
          'id': 'ar-geo',
          'entry_time': '2026-11-13T06:00:00Z',
          'exit_time': null,
          'source': 'mobile_geo',
          'geofence_id': 'gf-1',
        },
      ]);
      expect(await svc.manualPunch(), ManualPunchResult.geoNoPosition);
    });

    test('a locked month (55000) and a refusal (42501) are told apart',
        () async {
      stubSequence('attendance_records', [
        null, // no record today
        null, // no open night shift
        const PostgrestException(message: 'period_locked', code: '55000'),
      ]);
      expect(await svc.manualPunch(), ManualPunchResult.periodLocked);

      stubSequence('attendance_records', [
        null,
        null,
        const PostgrestException(
            message: 'new row violates row-level security policy',
            code: '42501'),
      ]);
      expect(await svc.manualPunch(), ManualPunchResult.denied);
    });
  });

  group('PdksErrors', () {
    test('recognises the lock trigger and the RPC body text', () {
      expect(
          PdksErrors.isPeriodLocked(
              const PostgrestException(message: 'x', code: '55000')),
          isTrue);
      expect(PdksErrors.isPeriodLocked(Exception('period_locked')), isTrue);
      expect(
          PdksErrors.isPeriodLocked(
              const PostgrestException(message: 'dup', code: '23505')),
          isFalse);
    });

    test('built-in tr / en / de texts exist for the new keys', () {
      for (final locale in [
        AppLocale.turkish,
        AppLocale.english,
        AppLocale.german
      ]) {
        final m = AppLocalizations.getTranslations(locale);
        for (final k in [
          PdksErrors.periodLockedKey,
          PdksErrors.notChangedKey,
          RejectedOperation.periodLockedKey,
          RejectedOperation.deniedKey,
        ]) {
          expect(m[k], isNotNull, reason: '$k missing for $locale');
        }
      }
    });
  });
}
