import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Real client over a fake PostgREST that applies the `eq.` filters.
SupabaseClient _client(Map<String, List<Map<String, dynamic>>> tables) =>
    SupabaseClient(
      'http://localhost',
      'sb_publishable_test',
      httpClient: MockClient((request) async {
        var rows = tables[request.url.pathSegments.last] ?? const [];
        request.url.queryParameters.forEach((column, value) {
          if (!value.startsWith('eq.')) return;
          rows = rows.where((r) => '${r[column]}' == value.substring(3)).toList();
        });
        return http.Response(
          jsonEncode(rows),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );

Map<String, dynamic> _row(String name, String channel) => {
      'tenant_id': 't',
      'platform_id': 'p',
      'release_channel': channel,
      'active': true,
      'brand_name': name,
    };

void main() {
  test('tenant override: two channel rows → the stable one, no error',
      () async {
    final service = BrandingService(
      supabase: _client({
        'platform_app_configs': [_row('Base', 'stable')],
        'tenant_app_configs': [_row('Dev', 'dev'), _row('Live', 'stable')],
      }),
    );
    expect((await service.load('p', tenantId: 't'))!.brandName, 'Live');
  });

  test('tenant override: two stable rows of one platform do not error',
      () async {
    final service = BrandingService(
      supabase: _client({
        'platform_app_configs': [_row('Base', 'stable')],
        'tenant_app_configs': [_row('A', 'stable'), _row('B', 'stable')],
      }),
    );
    expect((await service.load('p', tenantId: 't'))!.brandName, 'A');
  });

  testWidgets('no store URL → "open your app store" text, no button',
      (tester) async {
    await tester.pumpWidget(const AppUpdateRequiredApp(
      status: AppVersionStatus(current: '1.0.0', minimum: '2.0.0'),
    ));
    expect(find.text('app.update_required.open_store'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });

  test('open_store key exists in tr, en and de', () {
    for (final locale in [
      AppLocale.turkish,
      AppLocale.english,
      AppLocale.german,
    ]) {
      expect(AppLocalizations.getTranslations(locale),
          contains('app.update_required.open_store'));
    }
  });
}
