import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/supabase_fakes.dart';

/// Every `platform_app_configs` read takes the active `stable` row only.
void main() {
  const table = 'platform_app_configs';

  List<List<dynamic>> eqArgs(SupabaseHarness h) => h.queryByTable[table]!.calls
      .where((c) => c.memberName == #eq)
      .map((c) => c.positionalArguments)
      .toList();

  void expectStableActive(SupabaseHarness h) {
    expect(eqArgs(h), contains(equals(['release_channel', 'stable'])));
    expect(eqArgs(h), contains(equals(['active', true])));
  }

  test('branding', () async {
    final h = SupabaseHarness();
    h.stubFrom(table, result: <String, dynamic>{'brand_name': 'X'});
    final service = BrandingService(supabase: h.client);
    expect((await service.load('p'))!.brandName, 'X');
    expectStableActive(h);
  });

  test('version gate, incl. a server without the columns', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final h = SupabaseHarness();
    h.stubFrom(table, result: <Map<String, dynamic>>[
      {'brand_name': 'X'},
    ]);
    final r = await AppVersionGate.check(h.client, 'p');
    expect(r.status.updateRequired, isFalse);
    expect(r.storeUrl, isNull);
    expectStableActive(h);
  });
}
