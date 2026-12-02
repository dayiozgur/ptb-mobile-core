import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_fixflow/config/fixflow_app_screens.dart';

/// The office approvals inbox is wired into this app: `registerFixflowAppScreens()` (called in
/// `main()` before the first shell render) binds `/office/approvals` and
/// `/office/review` and registers the "Ofis onayları" menu entry, which the
/// core shows only when the server says the tenant has Protoolbag Ofis.
void main() {
  MenuItem item(String path) => MenuItem(itemKey: '', title: '', path: path);

  setUpAll(registerFixflowAppScreens);

  tearDown(OfficeServices.reset);

  test('office paths open the inbox', () {
    expect(ScreenResolver.hasScreen('/office/approvals'), isTrue);
    expect(ScreenResolver.resolve(item('/office/approvals')),
        isA<OfficeApprovalsInboxScreen>());
    expect(ScreenResolver.resolve(item('/office/review')),
        isA<OfficeApprovalsInboxScreen>());
  });

  test('menu entry: entitled → offered; not entitled / error → not offered',
      () async {
    Object? answer = {'enabled': true};
    OfficeServices.override(
      access: OfficeAccessService(
        fetchSwitches: () async {
          final a = answer;
          if (a is Exception) throw a;
          return a;
        },
        scope: () => 'tenant-x.person-x',
        ttl: Duration.zero,
      ),
    );
    expect(await MenuExtras.collect(platformId: 'platform-x'),
        [kOfficeApprovalsMenuItem]);

    answer = {'enabled': false};
    expect(await MenuExtras.collect(platformId: 'platform-x'), isEmpty);

    answer = Exception('office_disabled');
    expect(await MenuExtras.collect(platformId: 'platform-x'), isEmpty);
  });
}
