import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _t(String key) => '[$key]';

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('TenantRetention.fromJson', () {
    test('parses the four fields', () {
      final r = TenantRetention.fromJson({
        'locked_on': '2026-12-01T00:00:00Z',
        'delete_on': '2027-03-01T00:00:00Z',
        'held': false,
        'requested': false,
      })!;
      expect(r.deleteOn, DateTime.utc(2027, 3, 1));
      expect(r.visibleDeleteOn, DateTime.utc(2027, 3, 1));
      expect(r.showRequested, isFalse);
    });

    test('NULL and wrong shapes give null', () {
      expect(TenantRetention.fromJson(null), isNull);
      expect(TenantRetention.fromJson('x'), isNull);
    });

    test('held hides both the date and the requested line', () {
      final r = TenantRetention.fromJson(
          {'delete_on': '2027-03-01T00:00:00Z', 'held': true, 'requested': true})!;
      expect(r.visibleDeleteOn, isNull);
      expect(r.showRequested, isFalse);
    });

    test('requested shows the requested line', () {
      final r = TenantRetention.fromJson(
          {'delete_on': '2027-03-01T00:00:00Z', 'requested': true})!;
      expect(r.showRequested, isTrue);
    });
  });

  group('TenantRetentionService', () {
    test('caches per tenant: one call for repeated loads', () async {
      var calls = 0;
      final svc = TenantRetentionService(rpc: () async {
        calls++;
        return {'delete_on': '2027-03-01T00:00:00Z'};
      });
      await svc.load('t1');
      await svc.load('t1');
      expect(calls, 1);
      await svc.load('t2');
      expect(calls, 2);
    });

    test('concurrent loads share one call', () async {
      var calls = 0;
      final svc = TenantRetentionService(rpc: () async {
        calls++;
        return {'held': false};
      });
      await Future.wait([svc.load('t1'), svc.load('t1')]);
      expect(calls, 1);
    });

    test('NULL answer is cached as null', () async {
      var calls = 0;
      final svc = TenantRetentionService(rpc: () async {
        calls++;
        return null;
      });
      expect(await svc.load('t1'), isNull);
      expect(await svc.load('t1'), isNull);
      expect(calls, 1);
    });

    test('missing function: null, remembered', () async {
      var calls = 0;
      final svc = TenantRetentionService(rpc: () async {
        calls++;
        throw const PostgrestException(message: 'nope', code: 'PGRST202');
      });
      expect(await svc.load('t1'), isNull);
      expect(await svc.load('t1'), isNull);
      expect(calls, 1);
    });

    test('other error: null, not remembered (retried later)', () async {
      var calls = 0;
      final svc = TenantRetentionService(rpc: () async {
        calls++;
        if (calls == 1) throw Exception('network');
        return {'delete_on': '2027-03-01T00:00:00Z'};
      });
      expect(await svc.load('t1'), isNull);
      expect((await svc.load('t1'))?.deleteOn, DateTime.utc(2027, 3, 1));
      expect(calls, 2);
    });
  });

  group('deletion lines in the views', () {
    testWidgets('banner shows the requested line', (tester) async {
      await tester.pumpWidget(_host(const ReadOnlyLicenseBanner(
          translate: _t, deletionRequested: true)));
      expect(
          find.textContaining('[${LicenseKeys.deletionRequested}]'),
          findsOneWidget);
    });

    testWidgets('banner shows nothing extra without the flag', (tester) async {
      await tester.pumpWidget(
          _host(const ReadOnlyLicenseBanner(translate: _t)));
      expect(find.textContaining(LicenseKeys.deletionRequested), findsNothing);
    });

    testWidgets('locked view: requested line and date line', (tester) async {
      await tester.pumpWidget(_host(const LicenseLockedView(
          translate: _t,
          deletionRequested: true,
          deletionDateText: '1 Mar 2027')));
      expect(find.byKey(const Key('license-deletion-requested')),
          findsOneWidget);
      expect(find.byKey(const Key('license-data-deletion')), findsOneWidget);
    });

    testWidgets('locked view: neither line when nothing is known',
        (tester) async {
      await tester
          .pumpWidget(_host(const LicenseLockedView(translate: _t)));
      expect(find.byKey(const Key('license-deletion-requested')),
          findsNothing);
      expect(find.byKey(const Key('license-data-deletion')), findsNothing);
    });
  });
}
