import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../pem_common.dart';
import '../dashboard/pem_dashboard_service.dart';
import '../shared/pem_backend.dart';
import '../shared/pem_cost.dart';
import '../shared/pem_models.dart';

/// Saha enerji detayı verisi.
class PemSiteDetail {
  /// Son 30 günün günlük toplamları (veri olan günler, kronolojik), of the
  /// meters that make up the total of the site ([SiteTotalBasis]).
  final List<DailyConsumption> daily;

  /// The utility of [daily]: electricity, else the only one the site has.
  final String utilityType;

  /// The unit these meters carry, else the usual one of the utility.
  final String unit;

  /// The peak is the demand of the site ([SiteTotalBasis.isOneMainMeter]).
  final bool peakOfMainMeter;

  /// Cost of the same days, all utilities.
  final PemCost cost;

  /// Sahadaki aktif sayaçlar.
  final List<PemMeter> meters;

  /// Son 90 günün haftanın günü profili.
  final List<LoadProfilePoint> loadProfile;

  const PemSiteDetail({
    required this.daily,
    this.utilityType = 'electricity',
    this.unit = 'kWh',
    this.peakOfMainMeter = false,
    this.cost = const PemCost(),
    required this.meters,
    required this.loadProfile,
  });

  /// Null = nothing was measured in these days.
  double? get totalKwh =>
      daily.isEmpty ? null : daily.fold<double>(0, (s, d) => s + d.kwh);
  double? get peakKw => daily.fold(
      null, (s, d) => d.peakKw != null && (s == null || d.peakKw! > s) ? d.peakKw : s);
  bool get hasConsumption => daily.isNotEmpty;
}

/// Saha listesi + saha enerji detayı servisi.
///
/// Liste: `sites` (web LoadProfileService/ConsumptionService.listSites ile
/// aynı: id,name + kod/şehir; tenant + RLS) ve `fn_energy_site_benchmark`
/// (web Saha Kıyaslama varsayılanı: son 12 ay, `hdd`) sıralaması saha id'si
/// ile birleştirilir. Kıyaslama okunamazsa liste YİNE gösterilir.
///
/// Detay: `energy_readings_rollup` (bucket='day', son 30 gün) gün başına
/// toplanır; sayaçlar `energy_meters`; profil `fn_energy_load_profile`.
/// Same rules as the web and the database: sub-meters are not added to their
/// main meter, electricity not to water and gas, and a day is a calendar day
/// of the tenant ([pemRollupDay]).
class PemSitesService {
  PemSitesService({PemBackend? backend, DateTime Function()? clock})
      : _backend = backend ?? SupabasePemBackend(),
        _clock = clock ?? DateTime.now;

  final PemBackend _backend;
  final DateTime Function() _clock;

  /// Kıyaslama sürücüsü (web varsayılanı).
  static const String benchmarkDriver = 'hdd';

  Future<List<PemSite>> listSites() async {
    final rows = await _backend.sites(tenantId: _backend.tenantId);
    final byId = <String, Map<String, dynamic>>{};
    try {
      final w = PemWindow.lastDays(_clock(), 365);
      final bench = await _backend.siteBenchmark(
          from: w.fromIso, to: w.toIso, driver: benchmarkDriver);
      for (final b in bench) {
        final id = b['site_id']?.toString();
        if (id != null) byId[id] = b;
      }
    } catch (e) {
      Logger.warning('PEM site benchmark failed: $e');
    }
    return [
      for (final r in rows)
        PemSite(
          id: r['id']?.toString() ?? '',
          name: (r['name'] as String?)?.trim().isNotEmpty == true
              ? (r['name'] as String).trim()
              : '—',
          code: r['code']?.toString(),
          city: r['city']?.toString(),
        ).withBenchmark(byId[r['id']?.toString()]),
    ];
  }

  /// Arama süzgeci (ad / kod / şehir, büyük-küçük harf duyarsız).
  static List<PemSite> filter(List<PemSite> all, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return all;
    return all
        .where((s) => [s.name, s.code ?? '', s.city ?? '']
            .any((v) => v.toLowerCase().contains(q)))
        .toList();
  }

  /// Saha detayı. Günlük rollup hatası YUKARI fırlatılır (ana veri); sayaç ve
  /// profil okumaları hata durumunda boşa düşer.
  Future<PemSiteDetail> siteDetail(String siteId) async {
    final now = _clock();
    final w30 = PemWindow.lastDays(now, 30);
    final w90 = PemWindow.lastDays(now, 90);
    final tenantId = _backend.tenantId;

    // A day cut at local midnight starts up to 12 hours beside its calendar
    // day: ask for one day more on both sides, keep the days of the window.
    const day = Duration(days: 1);
    final asked = PemWindow(w30.from.subtract(day), w30.to.add(day));
    final results = await Future.wait<Object?>([
      _backend.siteDailyRollup(
          siteId: siteId,
          from: asked.fromIso,
          to: asked.toIso,
          tenantId: tenantId),
      _orNull(() => _backend.meters(siteId: siteId, tenantId: tenantId),
          'meters'),
      _safe(
          () => _backend.loadProfile(
              siteId: siteId, from: w90.fromIso, to: w90.toIso),
          'load profile'),
      _basis(siteId),
    ]);

    final read = results[1] as List<Map<String, dynamic>>?;
    final meters = (read ?? const []).map(PemMeter.fromRow).toList();
    final (answered, failure) =
        results[3] as (List<SiteTotalBasis>?, Object?);
    // Which meters count is not known at all: every meter would be too much.
    // No meter to see is the same as none read: a manager of the whole tenant
    // may read the readings but not the meters.
    if (failure != null && meters.isEmpty) throw failure;
    final basis = answered ?? SiteTotalBasis.ofMeters(meters);
    final counted = {for (final b in basis) ...b.meterIds};
    final rows = [
      for (final r in results[0] as List<Map<String, dynamic>>)
        if (_inWindow(pemRollupDay(r['bucket_start']), w30) &&
            // A server without the list that shows no meter either, or a row
            // that names none: it counts.
            ((answered == null && counted.isEmpty) ||
                r['meter_id'] == null ||
                counted.contains(r['meter_id'].toString())))
          r,
    ];
    final (utility, shown) = ofOneUtility(rows);
    return PemSiteDetail(
      daily: aggregateDaily(shown),
      utilityType: utility,
      unit: [
        for (final m in meters)
          if (pemUtilityOf(m.utilityType) == utility &&
              counted.contains(m.id) &&
              (m.unit ?? '').isNotEmpty)
            m.unit!,
        pemUtilityUnit(utility),
      ].first,
      peakOfMainMeter: SiteTotalBasis.isOneMainMeter(basis),
      cost: costOf(rows),
      meters: meters,
      loadProfile: (results[2] as List<Map<String, dynamic>>)
          .map(LoadProfilePoint.fromRow)
          .toList()
        ..sort((a, b) => a.dow.compareTo(b.dow)),
    );
  }

  Future<List<Map<String, dynamic>>> _safe(
          Future<List<Map<String, dynamic>>> Function() f, String what) async =>
      await _orNull(f, what) ?? const [];

  Future<List<Map<String, dynamic>>?> _orNull(
      Future<List<Map<String, dynamic>>> Function() f, String what) async {
    try {
      return await f();
    } catch (e) {
      Logger.warning('PEM site $what failed: $e');
      return null;
    }
  }

  /// The server's list of the counted meters, or why there is none. A server
  /// without the function (before 20261225390001) is no failure: the rule is
  /// applied to the meters here.
  Future<(List<SiteTotalBasis>?, Object?)> _basis(String siteId) async {
    try {
      final rows = await _backend.siteTotalBasis(siteIds: [siteId]);
      return (rows.map(SiteTotalBasis.fromRow).toList(), null);
    } catch (e) {
      final missing =
          e is PostgrestException && (e.code == 'PGRST202' || e.code == '42883');
      Logger.warning('PEM site total basis failed: $e');
      return (null, missing ? null : e);
    }
  }

  static bool _inWindow(DateTime? day, PemWindow w) =>
      day != null && !day.isBefore(w.from) && !day.isAfter(w.to);

  /// Electricity, else the only utility the site has: kWh of electricity, gas
  /// and water are no sum. Several without electricity → no rows.
  static (String, List<Map<String, dynamic>>) ofOneUtility(
      List<Map<String, dynamic>> rows) {
    String utility(Map<String, dynamic> r) => pemUtilityOf(r['utility_type']);

    final all = rows.map(utility).toSet();
    final shown = all.length == 1 ? all.single : 'electricity';
    return (
      shown,
      [
        for (final r in rows)
          if (utility(r) == shown) r,
      ],
    );
  }

  /// Cost of [rows]; a meter that consumed without a cost is counted as
  /// missing (the rule of `fn_pms_energy_by_dimension`).
  static PemCost costOf(List<Map<String, dynamic>> rows) {
    final meters = <String>{}, missing = <String>{};
    for (final r in rows) {
      final id = r['meter_id']?.toString();
      if (id == null) continue;
      meters.add(id);
      if (_n(r['cost']) == null && (_n(r['consumption_kwh']) ?? 0) != 0) {
        missing.add(id);
      }
    }
    return PemCost.sum(
      [for (final r in rows) (r['cost_currency'] as String?, _n(r['cost']))],
      missing: missing.length,
      meters: meters.length,
    );
  }

  /// Sayaç/utility başına günlük rollup satırlarını gün başına topla
  /// (kWh + maliyet toplamı; tepe = günün en yüksek sayaç tepesi).
  static List<DailyConsumption> aggregateDaily(
      List<Map<String, dynamic>> rows) {
    final kwh = <DateTime, double>{};
    final cost = <DateTime, double>{};
    final peak = <DateTime, double>{};
    for (final r in rows) {
      final d = pemRollupDay(r['bucket_start']);
      if (d == null) continue;
      kwh[d] = (kwh[d] ?? 0) + (_n(r['consumption_kwh']) ?? 0);
      final c = _n(r['cost']);
      if (c != null) cost[d] = (cost[d] ?? 0) + c;
      final pk = _n(r['peak_demand_kw']);
      if (pk != null && pk > (peak[d] ?? double.negativeInfinity)) peak[d] = pk;
    }
    final days = kwh.keys.toList()..sort();
    return [
      for (final d in days)
        DailyConsumption(day: d, kwh: kwh[d]!, cost: cost[d], peakKw: peak[d]),
    ];
  }

  static double? _n(Object? v) =>
      v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));
}
