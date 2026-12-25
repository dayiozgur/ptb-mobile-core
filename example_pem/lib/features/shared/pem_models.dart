import '../../pem_common.dart';

/// Calendar day of a rollup row (web `rollupCalendarDay`): the UTC date of
/// `bucket_start` + 12 hours. An imported day (00:00 UTC) and the day a device
/// bridge cuts at local midnight (21:00 UTC the day before, for Istanbul) of
/// the same calendar day both land on it.
DateTime? pemRollupDay(Object? bucketStart) {
  final at = DateTime.tryParse(bucketStart?.toString() ?? '')?.toUtc();
  return at == null ? null : pemUtcDay(at.add(const Duration(hours: 12)));
}

/// Utility of a row; without one it is electricity (web and database).
String pemUtilityOf(Object? raw) {
  final u = raw?.toString() ?? '';
  return u.isEmpty ? 'electricity' : u;
}

/// What a utility consumed, in its own unit.
class UtilityAmount {
  final String utilityType;
  final double amount;
  const UtilityAmount(this.utilityType, this.amount);

  String get unit => pemUtilityUnit(utilityType);
}

/// Which meters make up the total of the sites, for one utility
/// (`fn_energy_site_total_basis`).
class SiteTotalBasis {
  final String utilityType;

  /// Main meters in the total.
  final int mainMeters;

  /// Meters without a parent, of the sites that have no main meter.
  final int topMeters;
  final Set<String> meterIds;

  const SiteTotalBasis({
    required this.utilityType,
    required this.mainMeters,
    required this.topMeters,
    required this.meterIds,
  });

  factory SiteTotalBasis.fromRow(Map<String, dynamic> r) => SiteTotalBasis(
        utilityType: pemUtilityOf(r['utility_type']),
        mainMeters: (pemD(r['main_meters']) ?? 0).round(),
        topMeters: (pemD(r['top_meters']) ?? 0).round(),
        meterIds: {for (final id in (r['meter_ids'] as List?) ?? const []) '$id'},
      );

  /// The same rule for the [active] meters of ONE site (web `siteTotalMeterIds`,
  /// database `fn_energy_site_total_meters`): per utility the main meter when
  /// there is one, else the meters without a parent. A sub-meter counts again
  /// what its parent has counted.
  static List<SiteTotalBasis> ofMeters(Iterable<PemMeter> active) {
    final byUtility = <String, List<PemMeter>>{};
    for (final m in active) {
      if (m.id.isEmpty) continue;
      (byUtility[pemUtilityOf(m.utilityType)] ??= []).add(m);
    }
    return [
      for (final MapEntry(key: utility, value: group) in byUtility.entries)
        () {
          final main = group.where((m) => m.isSiteMain).toList();
          final top = main.isNotEmpty
              ? const <PemMeter>[]
              : group.where((m) => (m.parentMeterId ?? '').isEmpty).toList();
          return SiteTotalBasis(
            utilityType: utility,
            mainMeters: main.length,
            topMeters: top.length,
            meterIds: {for (final m in main.followedBy(top)) m.id},
          );
        }(),
    ];
  }

  /// Is the electricity total one main meter and nothing else? Only then is
  /// its peak the demand of the site. Not known = no.
  static bool isOneMainMeter(List<SiteTotalBasis>? basis) =>
      basis?.any((b) =>
          b.utilityType == 'electricity' &&
          b.mainMeters == 1 &&
          b.topMeters == 0) ??
      false;
}

/// Toplanmış tüketim noktası (bucket_start · utility) —
/// `fn_energy_consumption_rollup` satırı.
class ConsumptionTrendPoint {
  /// First calendar day of the bucket ([pemRollupDay]).
  final DateTime bucketStart;
  final String utilityType;
  final double totalKwh;

  /// Null = no cost, or costs in several currencies: never 0.
  final double? totalCost;
  final String? costCurrency;

  /// Highest single meter of the bucket. A server without `max_peak_kw`
  /// (before 20261225390002) sends the average over the meters only.
  final double? peakKw;
  final int readingCount;

  const ConsumptionTrendPoint({
    required this.bucketStart,
    required this.utilityType,
    required this.totalKwh,
    this.totalCost,
    this.costCurrency,
    this.peakKw,
    this.readingCount = 0,
  });

  static ConsumptionTrendPoint? fromRow(Map<String, dynamic> r) {
    final day = pemRollupDay(r['bucket_start']);
    if (day == null) return null;
    return ConsumptionTrendPoint(
      bucketStart: day,
      utilityType: pemUtilityOf(r['utility_type']),
      totalKwh: pemD(r['total_kwh']) ?? 0,
      totalCost: pemD(r['total_cost']),
      costCurrency: r['cost_currency'] as String?,
      peakKw: pemD(
          r[r.containsKey('max_peak_kw') ? 'max_peak_kw' : 'avg_peak_kw']),
      readingCount: (pemD(r['reading_count']) ?? 0).round(),
    );
  }
}

/// Boyut dilimi (utility ya da saha) — `fn_pms_energy_by_dimension` satırı.
class EnergyDimensionSlice {
  final String label;
  final double totalKwh;

  /// Share of the electricity; null = the server names none.
  final double? pct;

  /// Cost of the group; null = none, or in several currencies
  /// ([PemCost.mixedCurrency]).
  final double? totalCost;
  final String? costCurrency;

  /// Meters of the group, and those that consumed without a cost.
  final int meterCount;
  final int metersWithoutCost;

  const EnergyDimensionSlice({
    required this.label,
    required this.totalKwh,
    this.pct,
    this.totalCost,
    this.costCurrency,
    this.meterCount = 0,
    this.metersWithoutCost = 0,
  });

  factory EnergyDimensionSlice.fromRow(Map<String, dynamic> r) =>
      EnergyDimensionSlice(
        label: (r['label'] as String?) ?? '—',
        totalKwh: pemD(r['total_kwh']) ?? 0,
        totalCost: pemD(r['total_cost']),
        costCurrency: r['cost_currency'] as String?,
        meterCount: (pemD(r['meter_count']) ?? 0).round(),
        metersWithoutCost: (pemD(r['meters_without_cost']) ?? 0).round(),
        pct: pemD(r['pct']),
      );
}

/// Grafik için dönem başına toplam kWh.
class PeriodValue {
  final DateTime period;
  final double value;
  const PeriodValue(this.period, this.value);
}

/// Saha (sites satırı + varsa benchmark sonucu).
class PemSite {
  final String id;
  final String name;
  final String? code;
  final String? city;

  /// `fn_energy_site_benchmark` sonuçları (saha ölçümlü değilse null).
  final double? consumptionKwh;
  final double? intensityKwhPerDd;
  final int? rank;
  final String? validity;

  const PemSite({
    required this.id,
    required this.name,
    this.code,
    this.city,
    this.consumptionKwh,
    this.intensityKwhPerDd,
    this.rank,
    this.validity,
  });

  PemSite withBenchmark(Map<String, dynamic>? b) => b == null
      ? this
      : PemSite(
          id: id,
          name: name,
          code: code,
          city: city,
          consumptionKwh: pemD(b['consumption_kwh']),
          intensityKwhPerDd: pemD(b['intensity_kwh_per_dd']),
          rank: pemD(b['rank'])?.round(),
          validity: b['validity']?.toString(),
        );
}

/// One calendar day of a site.
class DailyConsumption {
  final DateTime day;
  final double kwh;

  /// Sum of the costs there are; null = no reading of the day has one.
  final double? cost;
  final double? peakKw;
  const DailyConsumption(
      {required this.day, required this.kwh, this.cost, this.peakKw});
}

/// Sayaç (`energy_meters`).
class PemMeter {
  final String id;
  final String? siteId;
  final String? controllerId;
  final String? utilityType;
  final String? meterRole;
  final String? unit;
  final String? readingKind;
  final String? source;
  final double? lastValue;
  final String? lastValueAt;
  final bool isSiteMain;

  /// The meter this one hangs below, if any.
  final String? parentMeterId;

  const PemMeter({
    required this.id,
    this.siteId,
    this.controllerId,
    this.utilityType,
    this.meterRole,
    this.unit,
    this.readingKind,
    this.source,
    this.lastValue,
    this.lastValueAt,
    this.isSiteMain = false,
    this.parentMeterId,
  });

  factory PemMeter.fromRow(Map<String, dynamic> r) => PemMeter(
        id: r['id']?.toString() ?? '',
        siteId: r['site_id']?.toString(),
        controllerId: r['controller_id']?.toString(),
        utilityType: r['utility_type']?.toString(),
        meterRole: r['meter_role']?.toString(),
        unit: r['unit']?.toString(),
        readingKind: r['reading_kind']?.toString(),
        source: r['source']?.toString(),
        lastValue: pemD(r['last_value']),
        lastValueAt: r['last_value_at']?.toString(),
        isSiteMain: r['is_site_main'] == true,
        parentMeterId: r['parent_meter_id']?.toString(),
      );

  /// Telemetri (controller bağlı) mı yoksa manuel mi — web meter-management
  /// ile aynı kural: `controller_id` doluysa telemetri.
  bool get isTelemetry => (controllerId ?? '').isNotEmpty;
}

/// Haftanın günü yük profili (`fn_energy_load_profile` satırı).
class LoadProfilePoint {
  final int dow; // 0 = Pazar … 6 = Cumartesi (Postgres EXTRACT(DOW))
  final double avgConsumptionKwh;

  /// Null = no reading of this weekday carries a demand.
  final double? maxPeakDemandKw;
  final double totalConsumptionKwh;
  final int dayCount;

  const LoadProfilePoint({
    required this.dow,
    required this.avgConsumptionKwh,
    this.maxPeakDemandKw,
    required this.totalConsumptionKwh,
    required this.dayCount,
  });

  factory LoadProfilePoint.fromRow(Map<String, dynamic> r) => LoadProfilePoint(
        dow: (pemD(r['dow']) ?? 0).round(),
        avgConsumptionKwh: pemD(r['avg_consumption_kwh']) ?? 0,
        maxPeakDemandKw: pemD(r['max_peak_demand_kw']),
        totalConsumptionKwh: pemD(r['total_consumption_kwh']) ?? 0,
        dayCount: (pemD(r['day_count']) ?? 0).round(),
      );
}

/// Anomali tespit penceresindeki bir gün
/// (`fn_energy_consumption_anomalies` satırı).
class AnomalyPoint {
  final DateTime day;
  final double? actualKwh;
  final double? predictedKwh;
  final double? deviationPct;
  final double? zScore;
  final bool isAnomaly;

  const AnomalyPoint({
    required this.day,
    this.actualKwh,
    this.predictedKwh,
    this.deviationPct,
    this.zScore,
    this.isAnomaly = false,
  });

  static AnomalyPoint? fromRow(Map<String, dynamic> r) {
    final d = DateTime.tryParse(r['period_day']?.toString() ?? '');
    if (d == null) return null;
    return AnomalyPoint(
      day: d.toUtc(),
      actualKwh: pemD(r['actual_kwh']),
      predictedKwh: pemD(r['predicted_kwh']),
      deviationPct: pemD(r['deviation_pct']),
      zScore: pemD(r['z_score']),
      isAnomaly: r['is_anomaly'] == true,
    );
  }
}

/// Alarm önceliği (`priorities`).
class PemPriority {
  final String id;
  final String name;
  final String? code;
  final String? color;
  final int? level;

  const PemPriority(
      {required this.id, required this.name, this.code, this.color, this.level});

  factory PemPriority.fromRow(Map<String, dynamic> r) => PemPriority(
        id: r['id']?.toString() ?? '',
        name: r['name']?.toString() ?? '',
        code: r['code']?.toString(),
        color: r['color']?.toString(),
        level: pemD(r['level'])?.round(),
      );

  /// Etiket: `alarm.priority.<code küçük harf>` (PMS ile aynı anahtarlar),
  /// yoksa DB `name`.
  String get label {
    final c = (code ?? '').trim().toLowerCase();
    if (c.isEmpty) return name;
    return pemT('alarm.priority.$c', name.isEmpty ? c : name);
  }
}

/// Tetiklenen enerji alarmı (`alarms`, ENERGY_* kodu).
class PemAlarm {
  final String id;
  final String? name;
  final String? code;
  final String? description;
  final int? category;
  final String? status;
  final String? startTime;
  final String? priorityId;
  final String? siteId;
  final PemPriority? priority;

  const PemAlarm({
    required this.id,
    this.name,
    this.code,
    this.description,
    this.category,
    this.status,
    this.startTime,
    this.priorityId,
    this.siteId,
    this.priority,
  });

  factory PemAlarm.fromRow(Map<String, dynamic> r,
          {Map<String, PemPriority> priorities = const {}}) =>
      PemAlarm(
        id: r['id']?.toString() ?? '',
        name: r['name']?.toString(),
        code: r['code']?.toString(),
        description: r['description']?.toString(),
        category: pemD(r['category'])?.round(),
        status: r['status']?.toString(),
        startTime: r['start_time']?.toString(),
        priorityId: r['priority_id']?.toString(),
        siteId: r['site_id']?.toString(),
        priority: priorities[r['priority_id']?.toString()],
      );

  /// Kapalı değilse "açık" (web dedup kuralı: `status <> 'closed'`).
  bool get isOpen => (status ?? '').toLowerCase() != 'closed';

  /// Başlık: ad, yoksa kod.
  String get title {
    final n = (name ?? '').trim();
    if (n.isNotEmpty) return n;
    final c = (code ?? '').trim();
    return c.isEmpty ? '—' : c;
  }

  /// Durum etiketi: `status.<code>` anahtarı, yoksa okunur kod.
  String get statusLabel {
    final s = (status ?? '').trim().toLowerCase();
    if (s.isEmpty) return '—';
    return pemT('status.$s', s[0].toUpperCase() + s.substring(1));
  }
}
