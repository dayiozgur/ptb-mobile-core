import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/widget_test_helpers.dart';

class _Roles extends Mock implements PermissionService {}

/// What a portal customer reads in an app of the team. That every address
/// leads here is tested with the real router of each app
/// (`example_*/test/portal_customer_test.dart`).
void main() {
  const browser = MethodChannel('plugins.flutter.io/url_launcher');
  late List<MethodCall> opened;
  late bool browserThere;
  String? copied;

  setUp(() async {
    await sl.reset();
    registerFake<LocalizationService>(buildFakeLocalization());
    InAppRoute.resetConfig();
    opened = [];
    browserThere = true;
    copied = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(browser, (call) async {
      opened.add(call);
      return browserThere;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
  });
  tearDown(() async {
    InAppRoute.resetConfig();
    sessionCoarseRole.value = null;
    await sl.reset();
  });

  Future<void> show(WidgetTester tester) => tester
      .pumpWidget(const MaterialApp(home: PortalLandingScreen()));

  group('the page', () {
    // Every app names its web address in one of these two ways.
    for (final (name, configure) in [
      ('its web origin',
          () => InAppRoute.configure(webOrigin: 'https://app.pms.example.com')),
      ('its host for links',
          () => InAppRoute.configure(appHosts: {'app.pms.example.com'})),
    ]) {
      testWidgets('says where the portal is ($name) and opens it',
          (tester) async {
        configure();
        await show(tester);
        expect(find.text('This app is for the team'), findsOneWidget);
        expect(find.text('app.pms.example.com/portal'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('portal_open')));
        await tester.pumpAndSettle();
        final launch = opened.singleWhere((c) => c.method == 'launch');
        expect((launch.arguments as Map)['url'],
            'https://app.pms.example.com/portal');
        expect(find.byType(SnackBar), findsNothing);
      });
    }

    testWidgets('no browser: said, and the address can be copied',
        (tester) async {
      InAppRoute.configure(appHosts: {'app.pms.example.com'});
      browserThere = false;
      await show(tester);
      await tester.tap(find.byKey(const ValueKey('portal_open')));
      await tester.pumpAndSettle();
      expect(find.textContaining('The browser did not open'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('portal_copy')));
      await tester.pump();
      expect(copied, 'https://app.pms.example.com/portal');
    });

    testWidgets('no address known: whom to ask, no dead button',
        (tester) async {
      await show(tester);
      expect(find.textContaining('Ask the company'), findsOneWidget);
      expect(find.byType(AppButton), findsNothing);
      expect(find.byTooltip('Sign out'), findsOneWidget);
    });

    testWidgets('fits a small phone with large text', (tester) async {
      InAppRoute.configure(appHosts: {'app.fixflow.protoolbag.com'});
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const PortalLandingScreen(),
      ));
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group('the role on the pages before the shell', () {
    late _Roles roles;
    setUp(() => registerFake<PermissionService>(roles = _Roles()));

    test('the one of the person signed in now, not of the one before',
        () async {
      sessionCoarseRole.value = CoarseRoles.admin;
      when(() => roles.getCoarseRole())
          .thenAnswer((_) async => CoarseRoles.customer);
      await sessionCoarseRole.ask();
      expect(sessionCoarseRole.value, CoarseRoles.customer);
    });

    test('not known (no connection): nothing is changed', () async {
      sessionCoarseRole.value = CoarseRoles.user;
      when(() => roles.getCoarseRole()).thenAnswer((_) async => null);
      await sessionCoarseRole.ask();
      expect(sessionCoarseRole.value, CoarseRoles.user);
    });
  });

  test('a customer: one page for every address', () {
    expect(RouteAccess.customerRedirect('/portal'), isNull);
    for (final address in ['/portal/tickets/7', '/portals', '/main', '/']) {
      expect(RouteAccess.customerRedirect(address), '/portal');
    }
  });
}
