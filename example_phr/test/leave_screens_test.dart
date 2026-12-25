// ignore_for_file: depend_on_referenced_packages
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_phr/features/admin/screens/admin_leave_requests_screen.dart';
import 'package:protoolbag_phr/features/ess/screens/leave_approvals_screen.dart';
import 'package:protoolbag_phr/features/ess/screens/my_hr_screen.dart';
import 'package:protoolbag_phr/features/ess/screens/my_leave_form_screen.dart';
import 'package:protoolbag_phr/features/ess/screens/my_leave_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// The leave pages against the server of 20261225300001-300007: types without
/// a balance, requests with an open point, refusals as a code.
void main() {
  late _FakeHr hr;

  setUp(() {
    hr = _FakeHr();
    sl.registerSingleton<LocalizationService>(_Keys());
    sl.registerSingleton<HrEssService>(hr);
  });
  tearDown(() => sl.reset());

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view
      ..physicalSize = const Size(1400, 2400)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: page));
    await tester.pumpAndSettle();
  }

  const tooFew = PostgrestException(
    message: 'leave_requests: insufficient leave balance',
    code: '23514',
    details: 'ERR_LEAVE_BALANCE',
    hint: '{"left":1,"asked":4,"type":"Annual","year":2026}',
  );

  testWidgets('a type that asks for no balance shows used days, not "0 left"',
      (tester) async {
    hr.balances = [
      LeaveBalance.fromJson(const {
        'leave_type_id': 't1', 'leave_type_name': 'Annual', 'entitled': 14,
        'used': 4, 'remaining': 10, 'needs_balance': true, //
      }),
      LeaveBalance.fromJson(const {
        'leave_type_id': 't2', 'leave_type_name': 'Sick', 'entitled': 7,
        'used': 3, 'remaining': null, 'needs_balance': false, //
      }),
    ];
    await show(tester, const MyLeaveScreen());
    expect(find.text('/ 14 gün'), findsOneWidget);
    expect(find.text('/ 7 gün'), findsNothing);
    expect(find.text('This leave type asks for no balance.'), findsOneWidget);
    expect(find.text('Kullanılan: 3'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  test('the chart leaves out types that ask for no balance', () {
    List<Object?> names(List<Map<String, dynamic>> rows) =>
        [for (final r in rows) r['leave_type_name']];
    expect(
        names(leaveChartRows([
          {'leave_type_name': 'Annual', 'remaining': 10, 'needs_balance': true},
          {'leave_type_name': 'Sick', 'remaining': 0, 'needs_balance': false},
          {'leave_type_name': 'Old server', 'remaining': 0},
        ])),
        ['Annual', 'Old server']);
    expect(leaveChartRows(null), isEmpty);
  });

  testWidgets('a request before the right begins says so', (tester) async {
    LeaveRequestRow row(String id, String? point) => LeaveRequestRow.fromJson(
        {'id': id, 'day_count': 2, 'status': 'pending', 'open_point': point});
    hr.requests = [
      row('a', null),
      row('b', 'before_right'),
      row('c', 'no_start_date'),
      row('d', 'something_new'),
    ];
    await show(tester, const MyLeaveScreen(initialTab: 1));
    expect(find.text('Before the right begins'), findsOneWidget);
    expect(find.text('The start date is missing'), findsOneWidget);
    expect(find.textContaining('something_new'), findsNothing);
  });

  group('new request', () {
    Future<void> send(WidgetTester tester) async {
      await show(tester, const Scaffold());
      tester.state<NavigatorState>(find.byType(Navigator)).push(
          MaterialPageRoute<bool>(
              builder: (_) => const MyLeaveFormScreen(balances: [
                    LeaveBalance(leaveTypeId: 't1', leaveTypeName: 'Annual'),
                  ])));
      await tester.pumpAndSettle();
      tester
          .widget<AppDropdown<String>>(find.byType(AppDropdown<String>))
          .onChanged!('t1');
      await tester.pump();
      final dates = find.byType(AppDatePicker);
      tester.widget<AppDatePicker>(dates.at(0)).onChanged!(
          DateTime(2026, 12, 28));
      await tester.pump();
      tester.widget<AppDatePicker>(dates.at(1)).onChanged!(
          DateTime(2026, 12, 31));
      await tester.pump();
      await tester.tap(find.byType(AppButton));
      await tester.pumpAndSettle();
    }

    testWidgets('the refusal names the days, never the raw answer',
        (tester) async {
      hr.createError = tooFew;
      await send(tester);
      expect(find.textContaining('Days you have left for 2026: 1 (Annual)'),
          findsOneWidget);
      expect(find.textContaining('PostgrestException'), findsNothing);
      expect(find.byType(MyLeaveFormScreen), findsOneWidget);
    });

    testWidgets('an unknown failure shows the general text only',
        (tester) async {
      hr.createError =
          const PostgrestException(message: 'column "x" does not exist');
      await send(tester);
      expect(find.text('İzin talebi oluşturulamadı'), findsOneWidget);
    });

    testWidgets('without a connection it is kept and said so', (tester) async {
      hr.created = {'queued': true, 'offline': true, 'opId': 'o1'};
      await send(tester);
      expect(hr.sent.single, {
        'type': 't1',
        'start': DateTime(2026, 12, 28),
        'end': DateTime(2026, 12, 31),
        'note': null,
      });
      expect(
          find.textContaining('Saved on this device while offline.'),
          findsOneWidget);
      expect(find.text('Leave request created'), findsNothing);
      expect(find.byType(MyLeaveFormScreen), findsNothing);
    });
  });

  group('approvals', () {
    setUp(() => hr.pending = [
          {'id': 'r1', 'staff': 'Ada', 'leave_type': 'Annual', 'day_count': 4},
          {'id': 'r2', 'staff': 'Can', 'leave_type': 'Annual', 'day_count': 1},
        ]);

    testWidgets('the approver reads why it was refused', (tester) async {
      hr.decideError = tooFew;
      await show(tester, const LeaveApprovalsScreen());
      await tester.tap(find.text('Approve').first);
      await tester.pumpAndSettle();
      expect(
          find.textContaining(
              'Not approved. Days the employee has left for 2026: 1'),
          findsOneWidget);
      expect(find.text('Approve'), findsNWidgets(2));
    });

    testWidgets('also on the list of the administration', (tester) async {
      hr.decideError = tooFew;
      sl.registerSingleton<AdminLeaveService>(_FakeAdminLeave());
      await show(tester, const AdminLeaveRequestsScreen());
      await tester.tap(find.text('Approve').first);
      await tester.pumpAndSettle();
      expect(
          find.textContaining(
              'Not approved. Days the employee has left for 2026: 1'),
          findsOneWidget);
    });

    testWidgets('after one decision the next request can be decided',
        (tester) async {
      await show(tester, const LeaveApprovalsScreen());
      await tester.tap(find.text('Approve').first);
      await tester.pumpAndSettle();
      expect(find.text('Ada'), findsNothing);
      expect(find.text('Can'), findsOneWidget);
      expect(find.text('Approve'), findsOneWidget);
    });
  });
}

class _FakeHr implements HrEssService {
  List<LeaveBalance> balances = [];
  List<LeaveRequestRow> requests = [];
  List<Map<String, dynamic>> pending = [];
  Object? createError;
  Object? decideError;
  Map<String, dynamic> created = {'id': 'n1'};
  final sent = <Map<String, Object?>>[];

  @override
  Future<String?> currentStaffId() async => 's1';
  @override
  Future<List<LeaveBalance>> leaveBalance() async => balances;
  @override
  Future<List<LeaveRequestRow>> myLeaveRequests({int limit = 50}) async =>
      requests;
  @override
  Future<List<Map<String, dynamic>>> pendingLeaveApprovals() async =>
      [...pending];

  @override
  Future<Map<String, dynamic>> createLeaveRequest({
    required String leaveTypeId,
    required DateTime startDate,
    required DateTime endDate,
    bool halfDayStart = false,
    bool halfDayEnd = false,
    String? note,
  }) async {
    if (createError != null) throw createError!;
    sent.add({
      'type': leaveTypeId, 'start': startDate, 'end': endDate, 'note': note, //
    });
    return created;
  }

  @override
  Future<void> decideLeave({
    required String leaveRequestId,
    required bool approve,
    String? note,
  }) async {
    if (decideError != null) throw decideError!;
    pending.removeWhere((r) => r['id'] == leaveRequestId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAdminLeave implements AdminLeaveService {
  @override
  Future<List<AdminLeaveRequestRow>> allLeaveRequests() async => const [
        AdminLeaveRequestRow(id: 'r1', staffName: 'Ada', status: 'pending'),
      ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Every keyword missing: the texts of the code show.
class _Keys implements LocalizationService {
  @override
  String translate(String key, {Map<String, dynamic>? params}) => key;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
