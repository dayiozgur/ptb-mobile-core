import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/menu_shell_harness.dart';
import '../../helpers/widget_test_helpers.dart';

class _Queue extends Mock implements OfflineSyncService {}

/// Two things the shell tells at its start came from two lines of work: an
/// address the router refused, and a write from offline that the server
/// refused. One does not swallow the other.
void main() {
  tearDown(tearDownMenuShell);

  testWidgets('a refused address and a refused write are both told',
      (tester) async {
    final shell = setUpMenuShell([
      menuRow('home', path: '/t/home'),
      menuRow('sites', path: '/t/sites', roles: ['ROLE_ADMIN']),
    ], role: 'ROLE_USER');
    final queue = _Queue();
    final refused = [
      RejectedOperation(
        PendingOperation(
          id: 'op-1',
          type: PendingOperationType.genericRpc,
          entityType: 'fn_crm_log_activity',
          data: const {},
          createdAt: DateTime.utc(2026, 1, 5),
        ),
        OperationRejection.denied,
        messageKey: 'write refused',
      ),
    ];
    when(() => queue.operationRejectedStream)
        .thenAnswer((_) => const Stream.empty());
    when(() => queue.takeUnseenRejections()).thenAnswer((_) {
      final list = List.of(refused);
      refused.clear();
      return list;
    });
    when(() => queue.isInitialized).thenReturn(true);
    when(() => queue.bindCurrentOwner()).thenAnswer((_) async {});
    when(() => queue.pendingCountListenable).thenReturn(ValueNotifier(2));
    registerFake<OfflineSyncService>(queue);

    // As the router of an app does it.
    await shell.menu.loadActive();
    expect(RouteAccess.canAccess('ROLE_USER', '/t/sites'), isFalse);
    RouteAccess.deniedRedirect('ROLE_USER');
    await pumpPhone(tester, const MainShellScreen());
    expect(find.byType(NoAccessScreen), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);

    // Below it: the drawer of the menu line, the indicator of the queue line.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(find.byType(NoAccessScreen), findsNothing);
    expect(find.byType(OfflinePendingIndicator), findsOneWidget);
    expect(find.text('2'), findsWidgets);
    await openDrawer(tester);
    expect(inDrawer('home'), findsOneWidget);
    expect(inDrawer('sites'), findsNothing);
  });
}
