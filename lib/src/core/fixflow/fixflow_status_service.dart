import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../entity/status_transition_rules.dart';
import '../localization/localization_service.dart';
import '../platform/builder_platform_filter.dart';
import '../storage/cache_manager.dart';
import '../utils/logger.dart';
import 'fixflow_models.dart';
import 'fixflow_session.dart';

/// FixFlow durum motoru istemcisi — web `PtbStatusService` ile aynı sözleşme:
///
/// - Tanımlar: `status_definitions` (entity_type + active), FixFlow platform
///   görünürlüğü ([BuilderPlatformFilter], web `applyPlatformFilter`),
///   `sort_order` sıralı; aynı `code` için tenant satırı (`is_system=false`)
///   sistem satırını yener. Ad, `metadata.i18n.name` anahtarı (yoksa sistem
///   satırında `status.<code>`) ile çevrilir. Durum ASLA sabit kodlanmaz.
/// - Geçişler: `status_transitions` (from-code'a göre, rol filtresi, hedefe
///   göre tekil). Form gerektiren geçişler mobilde sunulmaz.
/// - Yürütme: YALNIZ `status-transition` Edge Function. Durum kolonuna asla
///   doğrudan yazılmaz (trigger + kurallar + geçmiş + webhook EF'te).
class FixflowStatusService {
  final SupabaseClient _supabase;
  final FixflowSession _session;
  final String Function(String key)? _translate;
  final CacheManager? _cache;

  FixflowStatusService({
    required SupabaseClient supabase,
    FixflowSession? session,
    String Function(String key)? translate,
    CacheManager? cache,
  }) : _supabase = supabase,
       _session = session ?? AppFixflowSession(supabase),
       _translate = translate,
       _cache = cache;

  CacheManager? get _cacheOrNull {
    if (_cache != null) return _cache;
    return sl.isRegistered<CacheManager>() ? sl<CacheManager>() : null;
  }

  String _catalogKey(String entityType) =>
      'fixflow.statuses.${_session.tenantId ?? '-'}.$entityType';

  final Map<String, Future<FixflowStatusCatalog>> _memo = {};

  String _tr(String key) {
    if (_translate != null) return _translate(key);
    if (sl.isRegistered<LocalizationService>()) {
      return sl<LocalizationService>().translate(key);
    }
    return key;
  }

  /// Bir entity tipinin durum kataloğu (memoize; hata/boş önbelleğe alınmaz).
  Future<FixflowStatusCatalog> catalog(String entityType) {
    // Anahtar tenant'ı taşır: tenant değişiminde başka tenant'ın tanımları
    // (RLS tenant-scoped) sunulmaz.
    final key = '${_session.tenantId ?? 'null'}:$entityType';
    final pending = _memo[key];
    if (pending != null) return pending;
    final f = _fetchCatalog(entityType).then((c) {
      if (c.statuses.isEmpty) _memo.remove(key);
      return c;
    });
    _memo[key] = f;
    return f;
  }

  /// Önbelleği temizle (dil değişimi / durum yönetimi düzenlemesi).
  void clearCache() => _memo.clear();

  Future<FixflowStatusCatalog> _fetchCatalog(String entityType) async {
    try {
      var query = _supabase
          .from('status_definitions')
          .select(
            'id, code, name, color, is_initial, is_final, sort_order, is_system, metadata',
          )
          .eq('entity_type', entityType)
          .eq('active', true);
      query = BuilderPlatformFilter.apply(query, FixflowConstants.platformId);
      final res = await query.order('sort_order', ascending: true);
      final rows = (res as List).cast<Map<String, dynamic>>();
      // Çevrimdışı okuma için son başarılı katalog (şifreli önbellek, 7 gün).
      try {
        await _cacheOrNull?.set<List<dynamic>>(
          _catalogKey(entityType),
          rows,
          ttl: const Duration(days: 7),
        );
      } catch (_) {}
      return FixflowStatusCatalog(_dedupAndMap(rows));
    } catch (e) {
      Logger.error('FixFlow status definitions ($entityType) failed', e);
      try {
        final cached = await _cacheOrNull?.get<List<dynamic>>(
          _catalogKey(entityType),
        );
        if (cached != null && cached.isNotEmpty) {
          return FixflowStatusCatalog(
            _dedupAndMap([
              for (final r in cached) Map<String, dynamic>.from(r as Map),
            ]),
          );
        }
      } catch (_) {}
      return FixflowStatusCatalog.empty;
    }
  }

  List<FixflowStatus> _dedupAndMap(List<Map<String, dynamic>> rows) {
    final byCode = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      final code = row['code']?.toString();
      if (code == null || code.isEmpty) continue;
      final existing = byCode[code];
      if (existing == null || row['is_system'] != true) byCode[code] = row;
    }
    final list = byCode.values.map(_mapStatus).toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return list;
  }

  FixflowStatus _mapStatus(Map<String, dynamic> row) {
    final code = row['code'].toString();
    final name = StatusTransitionRules.localizedName(row, _tr);
    return FixflowStatus(
      code: code,
      name: name.isEmpty ? code : name,
      colorHex: row['color'] as String?,
      isInitial: row['is_initial'] == true,
      isFinal: row['is_final'] == true,
      sortOrder: (row['sort_order'] as num?)?.toInt() ?? 0,
    );
  }

  /// [currentStatus]'tan kullanıcının yapabileceği geçişler (web
  /// `getAvailableTransitions` ile aynı filtreler; ek olarak form gerektiren
  /// geçişler elenir). Hata → boş liste.
  Future<List<FixflowTransition>> availableTransitions(
    String entityType,
    String currentStatus,
  ) async {
    try {
      final res = await _supabase
          .from('status_transitions')
          .select(
            'id, name, tenant_id, required_roles, requires_comment, requires_confirmation, '
            'required_form_template_id, sort_order, '
            'from_status:status_definitions!from_status_id(code), '
            'to_status:status_definitions!to_status_id(id, code, name, color, is_initial, is_final, sort_order, is_system, metadata)',
          )
          .eq('entity_type', entityType)
          .eq('active', true)
          .order('sort_order', ascending: true);
      final rows = (res as List).cast<Map<String, dynamic>>();
      final roles = await _session.roles();
      final allowed = StatusTransitionRules.allowed(
        rows,
        entityType: entityType,
        fromCode: currentStatus,
        roles: roles,
        tenantId: _session.tenantId,
      );
      final out = <FixflowTransition>[
        for (final t in allowed)
          FixflowTransition(
            id: t.id,
            name: t.name,
            toStatus: _mapStatus(t.toRow),
            requiredRoles: t.requiredRoles,
            requiresComment: t.requiresComment,
            requiresConfirmation: t.requiresConfirmation,
          ),
      ];
      return out;
    } catch (e) {
      Logger.error(
        'FixFlow transitions ($entityType/$currentStatus) failed',
        e,
      );
      return const [];
    }
  }

  /// Durum geçişini `status-transition` EF ile yürüt (web
  /// `PtbStatusService.executeTransition`). Başarısızlıkta
  /// [FixflowTransitionException] fırlatır.
  Future<void> executeTransition({
    required String entityType,
    required String entityId,
    required String toStatus,
    String? comment,
  }) async {
    final body = <String, dynamic>{
      'entityType': entityType,
      'entityId': entityId,
      'toStatus': toStatus,
      if (comment != null && comment.trim().isNotEmpty)
        'comment': comment.trim(),
    };
    dynamic data;
    try {
      final res = await _supabase.functions.invoke(
        'status-transition',
        body: body,
      );
      data = res.data;
    } on FunctionException catch (e) {
      throw _fromBody(e.details) ??
          FixflowTransitionException(
            'EDGE_FUNCTION_ERROR',
            e.reasonPhrase ?? 'status-transition failed (${e.status})',
          );
    }
    if (data is Map) {
      if (data['success'] == false ||
          (data['error'] != null && data['success'] != true)) {
        throw _fromBody(data) ??
            const FixflowTransitionException(
              'ERR_UNKNOWN',
              'status-transition failed',
            );
      }
    }
    clearCache();
  }

  FixflowTransitionException? _fromBody(dynamic details) {
    if (details is Map) {
      final err = details['error'];
      if (err is Map) {
        return FixflowTransitionException(
          err['code']?.toString() ?? 'ERR_UNKNOWN',
          err['message']?.toString() ?? '',
        );
      }
      if (err is String) return FixflowTransitionException('ERR_UNKNOWN', err);
    }
    return null;
  }
}
