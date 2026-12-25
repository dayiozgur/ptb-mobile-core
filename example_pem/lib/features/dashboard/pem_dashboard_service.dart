import 'package:protoolbag_core/protoolbag_core.dart';

import '../../pem_common.dart';
import '../shared/pem_backend.dart';
import '../shared/pem_cost.dart';
import '../shared/pem_models.dart';

/// Pano dönemi: son 30 gün (günlük kova) ya da yıl başından beri (aylık kova —
/// web Enerji Kokpiti varsayılanı: YTD + `month`).
enum PemPeriod { last30Days, yearToDate }

extension PemPeriodX on PemPeriod {
  String get bucket => this == PemPeriod.last30Days ? 'day' : 'month';
}

/// Sorgu penceresi (UTC, web ile aynı: başlangıç 00:00:00.000Z, bitiş
/// 23:59:59.999Z).
class PemWindow {
  final DateTime from;
  final DateTime to;
  const PemWindow(this.from, this.to);

  String get fromIso => from.toIso8601String();
  String get toIso => to.toIso8601String();

  /// [now]'dan geriye [days] günlük pencere (bugün dahil).
  factory PemWindow.lastDays(DateTime now, int days) {
    final today = pemUtcDay(now.toUtc());
    return PemWindow(
      today.subtract(Duration(days: days - 1)),
      today.add(const Duration(
          hours: 23, minutes: 59, seconds: 59, milliseconds: 999)),
    );
  }

  /// Yıl başından bugüne.
  factory PemWindow.yearToDate(DateTime now) {
    final u = now.toUtc();
    final today = pemUtcDay(u);
    return PemWindow(
      DateTime.utc(u.year, 1, 1),
      today.add(const Duration(
          hours: 23, minutes: 59, seconds: 59, milliseconds: 999)),
    );
  }

  factory PemWindow.forPeriod(PemPeriod p, DateTime now) =>
      p == PemPeriod.last30Days
          ? PemWindow.lastDays(now, 30)
          : PemWindow.yearToDate(now);
}

/// Panonun dört manşet KPI'ı (web `CockpitKpis` paritesi): electricity of the
/// site totals.
class PemKpis {
  final double totalKwh;
  final PemCost cost;

  /// Highest single meter; null = no reading carries a demand.
  final double? peakDemandKw;

  /// The peak is the demand of the site ([SiteTotalBasis.isOneMainMeter]).
  final bool peakOfMainMeter;
  final int activeAlarms;
  const PemKpis({
    this.totalKwh = 0,
    this.cost = const PemCost(),
    this.peakDemandKw,
    this.peakOfMainMeter = false,
    this.activeAlarms = 0,
  });
}

/// Pano verisi.
class PemDashboardData {
  final PemPeriod period;
  final PemKpis kpis;

  /// Dönem başına toplam kWh (electricity) — trend grafiği.
  final List<PeriodValue> series;

  /// What each utility consumed, in its own unit, electricity first. No share:
  /// kWh and cubic metres have no common sum.
  final List<UtilityAmount> byUtility;

  /// En çok tüketen sahalar (`fn_pms_energy_by_dimension('site')`).
  final List<EnergyDimensionSlice> topSites;

  /// The amounts of [topSites] are electricity. A server without
  /// `fn_energy_site_total_basis` (before 20261225390002) adds every utility,
  /// so the page must not name one.
  final bool topSitesAreElectricity;

  /// En yeni sayaç verisi (null = hiç veri yok / okunamadı).
  final String? latestReadingAt;

  const PemDashboardData({
    required this.period,
    required this.kpis,
    required this.series,
    required this.byUtility,
    required this.topSites,
    this.topSitesAreElectricity = false,
    this.latestReadingAt,
  });

  /// Is there anything else than electricity to list?
  bool get hasOtherUtilities =>
      byUtility.any((u) => u.utilityType != 'electricity');

  /// Seçili dönemde (elektrik) tüketim verisi yok mu?
  bool get isEmpty => series.isEmpty;
}

/// Enerji panosu veri servisi — web `EnergyCockpitService` + kokpit bileşeninin
/// KPI/pivot mantığı. Tüm toplama SUNUCUDA (INVOKER RPC'ler, RLS kapsamı);
/// istemci yalnız önceden toplanmış satırları dönem/utility bazında katlar.
class PemDashboardService {
  PemDashboardService({PemBackend? backend, DateTime Function()? clock})
      : _backend = backend ?? SupabasePemBackend(),
        _clock = clock ?? DateTime.now;

  final PemBackend _backend;
  final DateTime Function() _clock;

  /// Panoyu yükle. Trend + saha dağılımı hataları YUKARI fırlatılır (ekran
  /// hata ile boş veriyi ayırt eder — web paritesi); alarm sayısı ve veri
  /// tazeliği hata durumunda 0 / null'a düşer.
  Future<PemDashboardData> load(PemPeriod period) async {
    final w = PemWindow.forPeriod(period, _clock());
    final orgId = _backend.organizationId;
    final tenantId = _backend.tenantId;

    final results = await Future.wait<Object?>([
      _backend.consumptionRollup(
          from: w.fromIso,
          to: w.toIso,
          bucket: period.bucket,
          organizationId: orgId),
      _backend.energyByDimension(
          dim: 'site',
          from: w.fromIso,
          to: w.toIso,
          bucket: period.bucket,
          organizationId: orgId),
      _safeAlarmCount(tenantId, orgId),
      _safeLatest(tenantId, orgId),
      _safeBasis(orgId),
    ]);

    final every = (results[0] as List<Map<String, dynamic>>)
        .map(ConsumptionTrendPoint.fromRow)
        .whereType<ConsumptionTrendPoint>()
        .toList();
    // The web counts electricity only: gas and water are cubic metres.
    final trend = [
      for (final p in every)
        if (p.utilityType == 'electricity') p,
    ];
    final sites = (results[1] as List<Map<String, dynamic>>)
        .map(EnergyDimensionSlice.fromRow)
        .toList()
      ..sort((a, b) => b.totalKwh.compareTo(a.totalKwh));

    final basis = results[4] as List<SiteTotalBasis>?;

    return PemDashboardData(
      period: period,
      kpis: computeKpis(trend, results[2] as int,
          sites: sites, basis: basis),
      series: pivotByPeriod(trend),
      byUtility: byUtility(every),
      topSites: sites,
      topSitesAreElectricity: basis != null,
      latestReadingAt: results[3] as String?,
    );
  }

  Future<int> _safeAlarmCount(String? tenantId, String? orgId) async {
    try {
      return await _backend.activeEnergyAlarmCount(
          tenantId: tenantId, organizationId: orgId);
    } catch (e) {
      Logger.warning('PEM active alarm count failed: $e');
      return 0;
    }
  }

  Future<String?> _safeLatest(String? tenantId, String? orgId) async {
    try {
      return await _backend.latestReadingAt(
          tenantId: tenantId, organizationId: orgId);
    } catch (e) {
      Logger.warning('PEM latest reading failed: $e');
      return null;
    }
  }

  /// Null = not known (also: a server without the function). The figures do not
  /// depend on it, only the name of the peak.
  Future<List<SiteTotalBasis>?> _safeBasis(String? orgId) async {
    try {
      final rows = await _backend.siteTotalBasis(organizationId: orgId);
      return rows.map(SiteTotalBasis.fromRow).toList();
    } catch (e) {
      Logger.warning('PEM site total basis failed: $e');
      return null;
    }
  }

  /// Trend satırlarından manşet KPI'lar (web `computeKpis` ile aynı: Σ kWh,
  /// para birimi başına Σ maliyet, en yüksek tek sayaç). [trend] = electricity;
  /// [sites] says how many meters have no cost.
  static PemKpis computeKpis(
    List<ConsumptionTrendPoint> trend,
    int alarms, {
    List<EnergyDimensionSlice> sites = const [],
    List<SiteTotalBasis>? basis,
  }) {
    var kwh = 0.0;
    double? peak;
    for (final p in trend) {
      kwh += p.totalKwh;
      final pk = p.peakKw;
      if (pk != null && (peak == null || pk > peak)) peak = pk;
    }
    final missing = sites.fold(0, (n, s) => n + s.metersWithoutCost);
    final meters = sites.fold(0, (n, s) => n + s.meterCount);
    return PemKpis(
      totalKwh: kwh,
      cost: PemCost.sum(
        [for (final p in trend) (p.costCurrency, p.totalCost)],
        // Every meter has a cost and a row has none: two currencies in it.
        mixed: meters > 0 &&
            missing == 0 &&
            trend.any((p) => p.totalCost == null && p.totalKwh != 0),
        missing: missing,
        meters: meters,
      ),
      peakDemandKw: peak,
      peakOfMainMeter: SiteTotalBasis.isOneMainMeter(basis),
      activeAlarms: alarms,
    );
  }

  /// Satırları dönem başına tek toplam kWh noktasına katla
  /// (web `rebuildChart` paritesi), kronolojik sıralı.
  static List<PeriodValue> pivotByPeriod(List<ConsumptionTrendPoint> trend) {
    final byPeriod = <DateTime, double>{};
    for (final p in trend) {
      byPeriod[p.bucketStart] = (byPeriod[p.bucketStart] ?? 0) + p.totalKwh;
    }
    final keys = byPeriod.keys.toList()..sort();
    return [for (final k in keys) PeriodValue(k, byPeriod[k]!)];
  }

  /// Amount per utility: electricity first, then by name.
  static List<UtilityAmount> byUtility(List<ConsumptionTrendPoint> rows) {
    final sum = <String, double>{};
    for (final p in rows) {
      sum[p.utilityType] = (sum[p.utilityType] ?? 0) + p.totalKwh;
    }
    final names = sum.keys.toList()
      ..sort((a, b) => a == 'electricity'
          ? -1
          : b == 'electricity'
              ? 1
              : a.compareTo(b));
    return [for (final u in names) UtilityAmount(u, sum[u]!)];
  }
}
