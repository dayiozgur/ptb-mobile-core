import 'package:supabase_flutter/supabase_flutter.dart';

import '../connectivity/connectivity_service.dart';
import '../connectivity/offline_sync_service.dart';
import '../di/service_locator.dart';
import '../entity/status_transition_rules.dart';
import '../errors/entitlement_errors.dart';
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
///
/// OFFLINE (see [requestTransition]): a status change asked for without a
/// connection is kept as a REQUEST in the durable write queue and sent to the
/// same Edge Function on reconnect, with the status the person was looking at
/// (`expectedStatus`). The server decides; nothing is ever written to the
/// status column from the device.
class FixflowStatusService {
  final SupabaseClient _supabase;
  final FixflowSession _session;
  final String Function(String key)? _translate;
  final CacheManager? _cache;
  final OfflineSyncService? _sync;
  final bool Function()? _isOffline;
  final Future<String?> Function(String entityType, String entityId)?
      _currentStatus;

  FixflowStatusService({
    required SupabaseClient supabase,
    FixflowSession? session,
    String Function(String key)? translate,
    CacheManager? cache,
    OfflineSyncService? offlineSync,
    bool Function()? isOffline,
    Future<String?> Function(String entityType, String entityId)? currentStatus,
  }) : _supabase = supabase,
       _session = session ?? AppFixflowSession(supabase),
       _translate = translate,
       _cache = cache,
       _sync = offlineSync,
       _isOffline = isOffline,
       _currentStatus = currentStatus;

  /// Queue operation type of a status-change request waiting to be sent.
  static const String transitionOpType = kFixflowTransitionOpType;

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
      // Kept for offline use (encrypted cache, 7 days): the rules and the
      // person's roles as last seen. Offline they only decide which REQUESTS
      // are offered — the server checks every request again.
      try {
        await _cacheOrNull?.set<Map<String, dynamic>>(
          _transitionsKey(entityType),
          {'rows': rows, 'roles': roles.toList()},
          ttl: const Duration(days: 7),
        );
      } catch (_) {}
      return _offered(rows, roles, entityType, currentStatus);
    } catch (e) {
      Logger.error(
        'FixFlow transitions ($entityType/$currentStatus) failed',
        e,
      );
      try {
        final cached = await _cacheOrNull
            ?.get<Map<String, dynamic>>(_transitionsKey(entityType));
        final rows = cached?['rows'];
        final roles = cached?['roles'];
        if (rows is List && roles is List) {
          return _offered(
            [for (final r in rows) Map<String, dynamic>.from(r as Map)],
            {for (final r in roles) r.toString()},
            entityType,
            currentStatus,
          );
        }
      } catch (_) {}
      return const [];
    }
  }

  String _transitionsKey(String entityType) =>
      'fixflow.transitions.${_session.tenantId ?? '-'}.${_session.userId ?? '-'}.$entityType';

  List<FixflowTransition> _offered(
    List<Map<String, dynamic>> rows,
    Set<String> roles,
    String entityType,
    String currentStatus,
  ) {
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
  }

  /// Durum geçişini `status-transition` EF ile yürüt (web
  /// `PtbStatusService.executeTransition`). Başarısızlıkta
  /// [FixflowTransitionException] fırlatır.
  ///
  /// [expectedStatus] = the status the person was looking at: the function
  /// then refuses with `ERR_STATUS_CHANGED` (409) instead of applying the
  /// change on top of someone else's (its own optimistic check; the web sends
  /// it too). Null = no such check (the direct online path, as before).
  ///
  /// [clientRequestId] = a uuid sent with every attempt of ONE request (the
  /// offline queue's key). The function remembers the request it applied and
  /// answers a repeated send with success instead of judging it against a
  /// status that has moved on since. A function that does not know the field
  /// yet ignores it.
  Future<void> executeTransition({
    required String entityType,
    required String entityId,
    required String toStatus,
    String? comment,
    String? expectedStatus,
    String? clientRequestId,
    bool rethrowLicenceRefusal = false,
  }) async {
    final body = <String, dynamic>{
      'entityType': entityType,
      'entityId': entityId,
      'toStatus': toStatus,
      if (comment != null && comment.trim().isNotEmpty)
        'comment': comment.trim(),
      if (expectedStatus != null && expectedStatus.isNotEmpty)
        'expectedStatus': expectedStatus,
      if (clientRequestId != null && clientRequestId.isNotEmpty)
        'clientRequestId': clientRequestId,
    };
    dynamic data;
    try {
      final res = await _supabase.functions.invoke(
        'status-transition',
        body: body,
      );
      data = res.data;
    } on FunctionException catch (e) {
      // The queue pauses on a licence refusal (402) instead of retrying.
      if (rethrowLicenceRefusal && isEntitlementError(e) != null) rethrow;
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

  // ============================================
  // OFFLINE REQUESTS
  // ============================================

  OfflineSyncService? get _syncOrNull {
    if (_sync != null) return _sync.isInitialized ? _sync : null;
    if (!sl.isRegistered<OfflineSyncService>()) return null;
    final s = sl<OfflineSyncService>();
    return s.isInitialized ? s : null;
  }

  bool get _offline {
    if (_isOffline != null) return _isOffline();
    return sl.isRegistered<ConnectivityService>() &&
        sl<ConnectivityService>().isOffline;
  }

  /// Status-change requests of [entityId] that still wait to be sent.
  Future<List<PendingOperation>> pendingTransitions(String entityId) async {
    final sync = _syncOrNull;
    if (sync == null) return const [];
    try {
      return await sync.pendingFor(entityId, entityType: transitionOpType);
    } catch (_) {
      return const [];
    }
  }

  /// Asks for a status change.
  ///
  /// Online → [executeTransition] now (answers `false`, as before).
  /// Offline → the request is put in the durable write queue (answers
  /// `true`) and sent on reconnect with [fromStatus] as `expectedStatus`.
  /// One waiting request per record: a second one is refused with
  /// `ERR_PENDING_EXISTS` (two queued changes of one record would be decided
  /// against a status neither of them saw).
  ///
  /// [label] (ticket code) and [toStatusName] are only for the notice the
  /// person gets if the server refuses the request later.
  Future<bool> requestTransition({
    required String entityType,
    required String entityId,
    required String fromStatus,
    required String toStatus,
    String? toStatusName,
    String? comment,
    String? label,
  }) async {
    final sync = _syncOrNull;
    if (sync == null || !_offline) {
      await executeTransition(
        entityType: entityType,
        entityId: entityId,
        toStatus: toStatus,
        comment: comment,
      );
      return false;
    }
    if ((await sync.pendingFor(entityId, entityType: transitionOpType))
        .isNotEmpty) {
      throw const FixflowTransitionException(
        'ERR_PENDING_EXISTS',
        'A status change for this record is already waiting to be sent.',
      );
    }
    final op = await sync.addOperation(
      type: PendingOperationType.update,
      entityType: transitionOpType,
      entityId: entityId,
      data: {
        'entityType': entityType,
        'entityId': entityId,
        'fromStatus': fromStatus,
        'toStatus': toStatus,
        if (toStatusName != null) 'toStatusName': toStatusName,
        if (comment != null && comment.trim().isNotEmpty)
          'comment': comment.trim(),
        if (label != null) 'label': label,
      },
    );
    Logger.info('Offline: status change queued (${op.id}, $entityType)');
    return true;
  }

  /// Replay handler of [transitionOpType] (registered with
  /// [OfflineSyncService]). `true` = done; a thrown [OfflineWriteRejected] =
  /// the server refused for good (the person is told, no retry); any other
  /// error = try again later (back-off).
  ///
  /// Safe to send twice: the request carries its id
  /// ([PendingOperation.clientRequestId]) and the status it was decided on.
  /// When an earlier attempt was applied but its answer was lost, a server
  /// that remembers request ids answers success again. One that does not yet
  /// (or could not remember this one) answers `ERR_STATUS_CHANGED`; the
  /// record is then read once and, if it IS in the requested status, the
  /// request counts as done.
  Future<bool> replayTransition(PendingOperation op) async {
    final d = op.data;
    final entityType = d['entityType']?.toString() ?? '';
    final entityId = d['entityId']?.toString() ?? '';
    final toStatus = d['toStatus']?.toString() ?? '';
    final params = <String, Object?>{
      'code': d['label']?.toString() ?? '',
      'status': d['toStatusName']?.toString() ?? toStatus,
    };
    if (entityType.isEmpty || entityId.isEmpty || toStatus.isEmpty) {
      throw const OfflineWriteRejected(OperationRejection.invalid,
          detail: 'incomplete queued status change');
    }
    try {
      await executeTransition(
        entityType: entityType,
        entityId: entityId,
        toStatus: toStatus,
        comment: d['comment']?.toString(),
        expectedStatus: d['fromStatus']?.toString(),
        clientRequestId: op.clientRequestId,
        rethrowLicenceRefusal: true,
      );
      return true;
    } on FixflowTransitionException catch (e) {
      switch (e.code) {
        case 'ERR_STATUS_CHANGED':
          final now = await _readCurrentStatus(entityType, entityId);
          if (now == toStatus) return true; // already there: nothing to do
          throw OfflineWriteRejected(
            OperationRejection.conflict,
            messageKey: 'fixflow.mobile.queued_conflict',
            fallback:
                'The status change for {{code}} saved while offline was not applied: the record was changed by someone else in the meantime. Open it and decide again.',
            params: params,
            detail: e.code,
          );
        case 'ERR_FORBIDDEN':
          throw OfflineWriteRejected(
            OperationRejection.denied,
            messageKey: 'fixflow.mobile.queued_denied',
            fallback:
                'The status change for {{code}} saved while offline was refused: you are not allowed to make it.',
            params: params,
            detail: e.code,
          );
        case 'ERR_INVALID_TRANSITION':
        case 'ERR_COMMENT_REQUIRED':
        case 'ERR_FORM_REQUIRED':
        case 'ERR_LEAD_AMOUNT_REQUIRED':
        case 'ERR_VALIDATION':
        case 'ERR_NOT_FOUND':
        case 'ERR_TABLE_NOT_ALLOWED':
          throw OfflineWriteRejected(
            OperationRejection.invalid,
            messageKey: 'fixflow.mobile.queued_invalid',
            fallback:
                'The status change for {{code}} to "{{status}}" saved while offline was refused by the server and discarded.',
            params: params,
            detail: e.code,
          );
      }
      rethrow; // ERR_INTERNAL, ERR_UNAUTHORIZED, gateway: try again later
    }
  }

  /// Status of the record right now (a read under the person's row rules).
  /// A failed read throws → the request stays queued and is tried again.
  Future<String?> _readCurrentStatus(String entityType, String entityId) async {
    if (_currentStatus != null) return _currentStatus(entityType, entityId);
    final table = _entityTables[entityType];
    if (table == null) return null;
    final row = await _supabase
        .from(table)
        .select('status')
        .eq('id', entityId)
        .maybeSingle();
    return row?['status']?.toString();
  }

  /// = the Edge Function's `ENTITY_TABLE_FALLBACK` for the FixFlow entities.
  static const Map<String, String> _entityTables = {
    FixflowConstants.ticketEntity: 'tickets',
    FixflowConstants.workRequestEntity: 'work_requests',
    FixflowConstants.maintenanceEntity: 'maintenances',
  };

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
