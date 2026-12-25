import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_crm/features/forecast/crm_forecast_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'helpers/fake_crm.dart';

class _Answer extends Fake implements PostgrestFilterBuilder<dynamic> {
  _Answer(this.rows);
  final Object rows;

  @override
  Future<R> then<R>(FutureOr<R> Function(dynamic value) onValue,
          {Function? onError}) =>
      Future<dynamic>.value(rows).then(onValue, onError: onError);
}

class _Client extends Fake implements SupabaseClient {
  _Client(this.rows);
  final Object rows;

  @override
  PostgrestFilterBuilder<T> rpc<T>(String fn,
          {Map<String, dynamic>? params, dynamic get = false}) =>
      _Answer(rows) as PostgrestFilterBuilder<T>;
}

/// A person without a quota for the period has no attainment: the server says
/// NULL, the phone wrote "%0 · 0 ₺" next to a red bar.
void main() {
  testWidgets('no quota: "—", a quota of which nothing is reached: %0',
      (tester) async {
    // The letters of the test font are wider than real ones.
    registerFakeLocalization(const {'crm.forecast.quarter': 'Q'});
    sl.registerSingleton<SupabaseClient>(_Client([
      {'owner_id': 'u1', 'owner_name': 'Without', 'quota_amount': 0, 'attainment_pct': null},
      {'owner_id': 'u2', 'owner_name': 'With', 'quota_amount': 50000, 'attainment_pct': 0},
    ]));
    addTearDown(sl.reset);
    await tester.pumpWidget(const MaterialApp(home: CrmForecastScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Ulaşım: —  ·  Kota —'), findsOneWidget);
    expect(find.text('Ulaşım: %0  ·  Kota 50.000 ₺'), findsOneWidget);
  });
}
