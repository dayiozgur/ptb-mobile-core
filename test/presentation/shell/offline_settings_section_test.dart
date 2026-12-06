import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'package:protoolbag_core/src/presentation/shell/settings/offline_settings_section.dart';

class _MockSync extends Mock implements OfflineSyncService {}

void main() {
  late _MockSync sync;
  var held = 0;
  var discards = 0;

  Widget host() => MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: OfflineSettingsSection(sync: sync))),
      );

  setUp(() {
    sync = _MockSync();
    held = 0;
    discards = 0;
    when(() => sync.isInitialized).thenReturn(true);
    when(() => sync.foreignHeldCount).thenAnswer((_) async => held);
    when(() => sync.discardForeign()).thenAnswer((_) async {
      discards++;
      final n = held;
      held = 0;
      return n;
    });
  });

  testWidgets('nothing waits: nothing is drawn', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('offline.foreign.section')), findsNothing);
  });

  testWidgets('shows the count of changes from another account', (tester) async {
    held = 3;
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(find.text('3 changes from another account are waiting'), findsOneWidget);
  });

  testWidgets('singular wording for one', (tester) async {
    held = 1;
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(find.text('1 change from another account is waiting'), findsOneWidget);
  });

  testWidgets('discard asks first; cancel keeps them', (tester) async {
    held = 2;
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('offline.foreign.discard')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('offline.foreign.cancel')));
    await tester.pumpAndSettle();
    expect(discards, 0);
    expect(find.byKey(const ValueKey('offline.foreign.section')), findsOneWidget);
  });

  testWidgets('confirmed discard deletes and hides the section', (tester) async {
    held = 2;
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('offline.foreign.discard')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('offline.foreign.confirm')));
    await tester.pumpAndSettle();
    expect(discards, 1);
    expect(find.byKey(const ValueKey('offline.foreign.section')), findsNothing);
  });
}
