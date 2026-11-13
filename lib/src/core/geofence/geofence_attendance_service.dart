import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../errors/access_errors.dart';
import '../hr/hr_ess_service.dart';
import '../hr/pdks_errors.dart';
import '../localization/localization_service.dart';
import '../map/map_models.dart';
import '../map/map_service.dart';
import '../notification/local_notification_service.dart';
import '../tenant/tenant_service.dart';
import '../time/app_clock.dart';
import '../utils/logger.dart';

/// Bir işletmenin geofence tanımı (`work_geofences`).
class WorkGeofence {
  final String id;
  final String name;
  final double latitude;
  final double longitude;
  final double radiusM;
  final String? siteId;
  final String? organizationId;

  const WorkGeofence({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.radiusM,
    this.siteId,
    this.organizationId,
  });

  factory WorkGeofence.fromJson(Map<String, dynamic> j) => WorkGeofence(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ??
            (sl.isRegistered<LocalizationService>()
                ? sl<LocalizationService>().translate('geofence.default_name')
                : 'geofence.default_name'),
        latitude: (j['latitude'] as num?)?.toDouble() ?? 0,
        longitude: (j['longitude'] as num?)?.toDouble() ?? 0,
        radiusM: (j['radius_m'] as num?)?.toDouble() ?? 150,
        siteId: j['site_id']?.toString(),
        organizationId: j['organization_id']?.toString(),
      );
}

/// Bir geo-punch sonucu (UI'a yansıtmak için).
class GeoPunchResult {
  final bool ok;
  final String event; // 'in' | 'out' | 'manual_in' | 'manual_out'
  final Map<String, dynamic> raw;
  const GeoPunchResult(
      {required this.ok, required this.event, this.raw = const {}});

  bool get isNoop => raw['noop'] == true;
  String? get error => raw['error']?.toString();
}

/// **Geofence tabanlı otomatik PDKS** — mobil konum motorunu (`MapService`)
/// işletme geofence'lerine bağlar; sınıra girince otomatik giriş, çıkınca
/// otomatik çıkış punch'ı atar (sunucu-taraflı doğrulamalı `fn_pdks_geo_punch`),
/// ve giriş anında konum-bazlı hava durumunu (`capture-weather` EF) kaydeder.
///
/// Ek olarak **manuel giriş/çıkış** fallback'i sağlar (geofence dışıysa veya GPS
/// yoksa; doğrudan `attendance_records` insert, `source='manual'`, RLS izinli).
/// An open `mobile_geo` punch is closed through `fn_pdks_geo_punch('out')`.
///
/// Ön-plan (foreground) çalışır; arka-plan geofence (uygulama kapalı) iOS'ta
/// Always izni + background modes gerektirir → sonraki faz.
class GeofenceAttendanceService {
  final SupabaseClient _supabase;

  GeofenceAttendanceService({required SupabaseClient supabase})
      : _supabase = supabase;

  MapService get _map => sl<MapService>();
  TenantService get _tenant => sl<TenantService>();
  HrEssService get _ess => sl<HrEssService>();

  final List<WorkGeofence> _geofences = [];
  StreamSubscription<GeofenceEvent>? _sub;
  bool _running = false;

  final _punchController = StreamController<GeoPunchResult>.broadcast();

  /// Punch olayları (UI dinler → snackbar / durum güncelle).
  Stream<GeoPunchResult> get punchStream => _punchController.stream;

  bool get isRunning => _running;
  List<WorkGeofence> get geofences => List.unmodifiable(_geofences);

  /// Şu an herhangi bir işyeri geofence'i içinde miyiz?
  bool get isOnSite => _geofences.any((g) => _map.isInsideRegion(g.id));

  /// İçinde bulunduğumuz geofence (yoksa null).
  WorkGeofence? get currentGeofence {
    for (final g in _geofences) {
      if (_map.isInsideRegion(g.id)) return g;
    }
    return null;
  }

  /// Mevcut konumdan en yakın işyeri geofence merkezine mesafe (metre) — yoksa null.
  /// UI'da "dışarıdasınız · en yakın X m" göstermek için (kalibrasyon/tanı).
  double? get nearestDistanceM {
    final pos = _map.currentPosition;
    if (pos == null || _geofences.isEmpty) return null;
    double best = double.infinity;
    for (final g in _geofences) {
      final d = _map.calculateDistance(
          pos.latitude, pos.longitude, g.latitude, g.longitude);
      if (d < best) best = d;
    }
    return best.isFinite ? best : null;
  }

  /// Kullanıcının tenant'ına ait aktif işyeri geofence'leri (RLS kapsamlı).
  Future<List<WorkGeofence>> loadGeofences() async {
    try {
      final res = await _supabase
          .from('work_geofences')
          .select(
              'id, name, latitude, longitude, radius_m, site_id, organization_id')
          .eq('active', true)
          .inFilter('kind', ['attendance', 'both']);
      final list = (res as List)
          .map(
              (e) => WorkGeofence.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      _geofences
        ..clear()
        ..addAll(list);
      return list;
    } catch (e) {
      Logger.error('work_geofences yüklenemedi', e);
      return [];
    }
  }

  /// Oto-PDKS'i başlat: izin + geofence'leri yükle + motora ekle + takip + dinle.
  Future<bool> start() async {
    if (_running) return true;
    final ok = await _map.checkLocationPermission();
    if (!ok) {
      Logger.warning('geofence-pdks: konum izni yok');
      return false;
    }
    await loadGeofences();
    _map.clearGeofences();
    // ÖNEMLİ: dinleyiciyi addGeofence'ten ÖNCE bağla — mevcut konum zaten
    // set'liyse (önceki takip döngüsünden) addGeofence anında enter tetikler;
    // dinleyici geç bağlanırsa bu ilk punch KAÇAR (re-toggle'da sessiz no-punch).
    _sub = _map.geofenceEventStream.listen(_onEvent);
    for (final g in _geofences) {
      _map.addGeofence(GeofenceRegion(
        id: g.id,
        center: LatLng(g.latitude, g.longitude),
        radiusMeters: g.radiusM,
        name: g.name,
        type: GeofenceType.site,
        metadata: {'geofence_id': g.id, 'site_id': g.siteId},
      ));
    }
    await _map.startLocationTracking(distanceFilter: 15);
    _running = true;
    Logger.info('geofence-pdks: başladı (${_geofences.length} işyeri)');
    return true;
  }

  /// Oto-PDKS'i durdur.
  void stop() {
    _sub?.cancel();
    _sub = null;
    _map.stopLocationTracking();
    _map.clearGeofences();
    _running = false;
    Logger.info('geofence-pdks: durdu');
  }

  Future<void> _onEvent(GeofenceEvent ev) async {
    WorkGeofence? g;
    for (final x in _geofences) {
      if (x.id == ev.regionId) {
        g = x;
        break;
      }
    }
    if (g == null) return;
    final event = ev.eventType == GeofenceEventType.enter ? 'in' : 'out';
    await _geoPunch(g, event, ev.position.latitude, ev.position.longitude);
    if (event == 'in') {
      unawaited(_captureWeather(g));
    }
  }

  /// Geofence-doğrulamalı punch (sunucu mesafe kontrolü yapar).
  Future<GeoPunchResult> _geoPunch(
    WorkGeofence g,
    String event,
    double lat,
    double lon, {
    double? accuracy,
  }) async {
    try {
      final res = await _supabase.rpc('fn_pdks_geo_punch', params: {
        'p_geofence_id': g.id,
        'p_event': event,
        'p_lat': lat,
        'p_lon': lon,
        if (accuracy != null) 'p_accuracy': accuracy,
      });
      final map =
          res is Map ? Map<String, dynamic>.from(res) : <String, dynamic>{};
      final result =
          GeoPunchResult(ok: map['ok'] == true, event: event, raw: map);
      if (result.ok && !result.isNoop) {
        _notifyPunch(event, g.name);
      }
      _punchController.add(result);
      return result;
    } catch (e) {
      Logger.error('fn_pdks_geo_punch hata', e);
      final r = GeoPunchResult(
          ok: false, event: event, raw: {'error': errorCodeOf(e)});
      _punchController.add(r);
      return r;
    }
  }

  /// UI'dan tetiklenen geofence punch: mevcut konumu alıp doğrulamalı punch atar.
  Future<GeoPunchResult> punchHere(WorkGeofence g, String event) async {
    final pos = _map.currentPosition;
    if (pos == null) {
      final r = GeoPunchResult(
          ok: false, event: event, raw: {'error': 'no_position'});
      _punchController.add(r);
      return r;
    }
    return _geoPunch(g, event, pos.latitude, pos.longitude);
  }

  /// Başarılı giriş/çıkışta cihaz (local) bildirimi göster.
  void _notifyPunch(String event, [String? place]) {
    final isIn = event.contains('in');
    final loc = sl<LocalizationService>();
    // Saat tenant saat diliminde (kaydın work_date'i ile tutarlı).
    final time = AppClock.hm(DateTime.now().toUtc());
    final body = place != null && place.isNotEmpty
        ? '$place · $time'
        : loc.translate('pdks.punch.at_time', params: {'time': time});
    try {
      sl<LocalNotificationService>().show(
        title:
            loc.translate(isIn ? 'pdks.punch.in_done' : 'pdks.punch.out_done'),
        body: body,
        id: isIn ? 1001 : 1002,
      );
    } catch (_) {}
  }

  Future<void> _captureWeather(WorkGeofence g) async {
    try {
      await _supabase.functions.invoke('capture-weather', body: {
        'geofence_id': g.id,
        'lat': g.latitude,
        'lon': g.longitude,
        if (g.siteId != null) 'site_id': g.siteId,
      });
    } catch (e) {
      Logger.warning('capture-weather hata: $e');
    }
  }

  // ── Manuel fallback (geofence dışı / GPS yok) — doğrudan insert, source=manual ──

  Future<GeoPunchResult> manualClockIn() async {
    try {
      final staffId = await _ess.currentStaffId();
      if (staffId == null) {
        return const GeoPunchResult(
            ok: false, event: 'manual_in', raw: {'error': 'no_staff'});
      }
      final today = AppClock.todayYmd();
      final open = await _findOpenPunch(staffId);
      if (open != null) {
        return const GeoPunchResult(
            ok: true,
            event: 'manual_in',
            raw: {'noop': true, 'reason': 'already_in'});
      }
      final uid = _supabase.auth.currentUser?.id;
      await _supabase.from('attendance_records').insert({
        'tenant_id': _tenant.currentTenantId,
        'staff_id': staffId,
        'work_date': today,
        'entry_time': DateTime.now().toUtc().toIso8601String(),
        'source': 'manual',
        'created_by': uid,
        'updated_by': uid,
      });
      const r = GeoPunchResult(ok: true, event: 'manual_in', raw: {});
      _notifyPunch('in');
      _punchController.add(r);
      return r;
    } catch (e) {
      Logger.error('manualClockIn hata', e);
      return GeoPunchResult(
          ok: false, event: 'manual_in', raw: {'error': errorCodeOf(e)});
    }
  }

  Future<GeoPunchResult> manualClockOut() async {
    try {
      final staffId = await _ess.currentStaffId();
      if (staffId == null) {
        return const GeoPunchResult(
            ok: false, event: 'manual_out', raw: {'error': 'no_staff'});
      }
      final open = await _findOpenPunch(staffId);
      if (open == null) {
        return const GeoPunchResult(
            ok: true,
            event: 'manual_out',
            raw: {'noop': true, 'reason': 'no_open_punch'});
      }
      // A geofence punch is closed only by fn_pdks_geo_punch('out'): the
      // server re-checks the distance and stamps the row (a direct update of
      // a 'mobile_geo' row is refused by RLS — 0 rows).
      if (open['source']?.toString() == 'mobile_geo') {
        final gid = open['geofence_id']?.toString();
        if (gid == null || gid.isEmpty) {
          return const GeoPunchResult(
              ok: false, event: 'manual_out', raw: {'error': 'out_of_range'});
        }
        WorkGeofence? g;
        for (final x in _geofences) {
          if (x.id == gid) g = x;
        }
        g ??= WorkGeofence(
            id: gid, name: '', latitude: 0, longitude: 0, radiusM: 0);
        return await punchHere(g, 'out');
      }
      final uid = _supabase.auth.currentUser?.id;
      final rows = await _supabase
          .from('attendance_records')
          .update({
            'exit_time': DateTime.now().toUtc().toIso8601String(),
            'updated_by': uid,
          })
          .eq('id', open['id'] as Object)
          .select('id');
      if ((rows as List).isEmpty) {
        return const GeoPunchResult(
            ok: false, event: 'manual_out', raw: {'error': 'not_changed'});
      }
      const r = GeoPunchResult(ok: true, event: 'manual_out', raw: {});
      _notifyPunch('out');
      _punchController.add(r);
      return r;
    } catch (e) {
      Logger.error('manualClockOut hata', e);
      return GeoPunchResult(
          ok: false, event: 'manual_out', raw: {'error': errorCodeOf(e)});
    }
  }

  /// Short, stable code for a failed punch (never the raw exception text,
  /// which carries SQL / policy names): `period_locked` · `denied` · `failed`.
  static String errorCodeOf(Object error) {
    if (PdksErrors.isPeriodLocked(error)) return 'period_locked';
    if (AccessErrors.isDenied(error)) return 'denied';
    return 'failed';
  }

  /// Açık (çıkışsız) punch — `fn_pdks_geo_punch` ile aynı kural: tenant-yerel
  /// bugünün açık kaydı ya da önceki tenant-gününden son 16 saat içinde
  /// başlamış açık kayıt (gece vardiyası gece yarısını geçince çıkış
  /// yapılabilsin). `work_date` TENANT saat dilimine göredir (cihaza göre değil).
  Future<Map<String, dynamic>?> _findOpenPunch(String staffId) async {
    final nowUtc = DateTime.now().toUtc();
    final today = AppClock.todayYmd(nowUtc);
    final yesterday = AppClock.ymd(nowUtc.subtract(const Duration(hours: 24)));
    final since = nowUtc.subtract(const Duration(hours: 16));
    final rows = await _supabase
        .from('attendance_records')
        .select('id, work_date, entry_time, source, geofence_id')
        .eq('staff_id', staffId)
        .inFilter('work_date', [today, yesterday])
        .filter('exit_time', 'is', null)
        .order('entry_time', ascending: false)
        .limit(5);
    for (final r in (rows as List)) {
      final m = Map<String, dynamic>.from(r as Map);
      if (m['work_date']?.toString() == today) return m;
      final e = DateTime.tryParse(m['entry_time']?.toString() ?? '');
      if (e != null && e.toUtc().isAfter(since)) return m;
    }
    return null;
  }

  void dispose() {
    stop();
    _punchController.close();
  }
}
