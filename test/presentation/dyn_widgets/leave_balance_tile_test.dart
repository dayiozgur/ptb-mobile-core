import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_core/src/presentation/dyn_widgets/dashboard_hr_widgets.dart';

import '../../helpers/widget_test_helpers.dart';

class _Hr extends Mock implements HrEssService {}

void main() {
  tearDown(() => sl.reset());

  testWidgets('sick leave adds nothing to the days that are left',
      (tester) async {
    final hr = _Hr();
    when(hr.leaveBalance).thenAnswer((_) async => const [
          LeaveBalance(entitled: 14, used: 4, remaining: 10),
          LeaveBalance(entitled: 30, used: 3, remaining: null),
        ]);
    registerFake<HrEssService>(hr);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: LeaveBalanceTile(
            descriptor: DashboardWidgetDescriptor(
                id: 'w1', type: 'leave_balance')),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('10'), findsOneWidget);
    expect(find.text('/ 14 days left'), findsOneWidget);
    expect(
        tester
            .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator))
            .value,
        closeTo(4 / 14, 1e-9));
  });
}
