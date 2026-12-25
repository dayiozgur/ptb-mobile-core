import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_core/src/presentation/dyn_widgets/dyn_content_widgets.dart';

import '../../helpers/menu_shell_harness.dart';

/// The button of a page built in the console asks for the right ONCE, when it
/// is pressed — as the drawer, search and tiles do. A page that is open stays
/// under the person's hands when the app is drawn again (another theme or
/// language) after the menu changed.
void main() {
  tearDown(tearDownMenuShell);

  testWidgets('the opened page is not swapped when the app is drawn again',
      (tester) async {
    final shell = setUpMenuShell([
      menuRow('deals', path: '/t/deals', permission: ['crm.view']),
    ], role: 'ROLE_USER', codes: {'crm.view'});
    await shell.menu.loadActive();

    Widget app(Brightness brightness) => MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: const Scaffold(
            body: DynButtonWidget({'label': 'Go', 'clickRoute': '/t/deals'}),
          ),
        );
    await tester.pumpWidget(app(Brightness.light));
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    expect(find.text('page /t/deals'), findsOneWidget);

    // The right is taken away; the address answers "no" from now on …
    shell.serve(codes: {'other.view'});
    await shell.menu.loadActive(forceRefresh: true);
    expect(RouteAccess.allows('/t/deals'), isFalse);
    await tester.pumpWidget(app(Brightness.dark));
    await tester.pumpAndSettle();
    expect(find.text('page /t/deals'), findsOneWidget,
        reason: 'what the person is working on stays');

    // … also for the button.
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    expect(find.byType(NoAccessScreen), findsOneWidget);
  });
}
