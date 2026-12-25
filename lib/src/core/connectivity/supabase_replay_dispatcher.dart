import 'package:supabase_flutter/supabase_flutter.dart';

import '../ppm/ppm_timesheet_errors.dart';
import '../utils/logger.dart';
import 'client_row_id.dart';
import 'offline_sync_service.dart';

/// Çevrimdışıyken kuyruğa alınmış generic write işlemlerini ([PendingOperation])
/// bağlantı gelince doğru Supabase çağrısına map eden replay dispatcher'ı.
///
/// FORM-SUBMIT DIŞI write akışları için tasarlanmıştır:
///  * [PendingOperationType.genericRpc]   → `client.rpc(fn, params: ...)`
///    (durum-değişimi, worklog-logla, aktivite-log, onay/red gibi RPC yazımları)
///  * [PendingOperationType.tableInsert]  → `client.from(table).insert(row)`
///    (düz tablo-insert akışları)
///
/// [OfflineSyncService.registerDefaultHandler] ile tek noktadan bağlanır; her
/// fonksiyon/tablo için ayrı handler kaydına gerek kalmaz.
///
/// GÜVENLİK — allow-list: kuyruk diskte durur; keyfi/enjekte edilmiş bir
/// kuyruk kaydının rastgele RPC ya da tablo-insert çalıştırmasını önlemek için
/// yalnız [allowedRpcFunctions] / [allowedTables] içindeki adlar replay edilir.
/// Liste dışı işlem ÇALIŞTIRILMAZ: uyarı loglanır ve `false` döner (işlem
/// retry döngüsünde dead-letter'a düşer, incelenebilir). Yeni bir offline
/// write akışı eklerken adı buradaki varsayılan listeye (ya da wiring
/// noktasındaki özel listeye) eklemek ŞARTTIR.
///
/// Sözleşme ([OperationHandler] ile uyumlu):
///  * başarı → `true` döner (işlem kuyruktan düşer)
///  * Supabase hatası → hatayı FIRLATIR; OfflineSyncService yakalar, retry
///    sayacını artırır ve gerçek hata mesajını `lastError`'a yazar
///  * desteklenmeyen tip (create/update/delete) → `false` (bu tipler entity
///    handler'larına bırakılır; dispatcher sessizce devralmaz)
///  * allow-list dışı fn/tablo → `false` + uyarı logu (çağrı YAPILMAZ)
class SupabaseReplayDispatcher {
  SupabaseReplayDispatcher(
    this._client, {
    Set<String>? allowedRpcFunctions,
    Set<String>? allowedTables,
    Map<String, String>? requestIdParams,
    Set<String>? clientIdTables,
  })  : _allowedRpcFunctions =
            allowedRpcFunctions ?? defaultAllowedRpcFunctions,
        _allowedTables = allowedTables ?? defaultAllowedTables,
        _requestIdParams = requestIdParams ?? defaultRequestIdParams,
        _clientIdTables = clientIdTables ?? defaultClientIdTables;

  final SupabaseClient _client;

  /// Replay edilmesine izin verilen RPC fonksiyon adları.
  final Set<String> _allowedRpcFunctions;

  /// Replay edilmesine izin verilen insert tablo adları.
  final Set<String> _allowedTables;

  /// RPC → name of its request-id parameter.
  final Map<String, String> _requestIdParams;

  /// Tables whose inserts are sent with the request id as the row `id`.
  final Set<String> _clientIdTables;

  /// RPCs that take the client's request id and write once per id (a second
  /// send returns the first result). The queue's key
  /// ([PendingOperation.clientRequestId]) is sent under this parameter on
  /// every attempt. Server side: `fn_ppm_log_work(…, p_client_request_id)`
  /// (platform migration `*_ppm_log_work_client_request_id.sql`) and
  /// `fn_crm_log_activity(…, p_client_request_id)` (a repeat returns the first
  /// activity; until the migration is applied PostgREST answers `PGRST202` and
  /// the call is sent once more without the id). Add a function here only
  /// when the server declares the parameter.
  static const Map<String, String> defaultRequestIdParams = {
    'fn_ppm_log_work': 'p_client_request_id',
    'fn_crm_log_activity': 'p_client_request_id',
  };

  /// PostgREST: no function with this name and these argument names.
  static const String _noSuchFunction = 'PGRST202';

  /// Bilinen offline-write RPC'leri (mobil akışların çağırdığı yazımlar).
  static const Set<String> defaultAllowedRpcFunctions = {
    // PPM
    'fn_ppm_log_work',
    'fn_reorder_backlog',
    // CRM aksiyonları
    'fn_crm_log_activity',
    'fn_crm_complete_activity',
    'fn_crm_log_next_step',
    // HR / PDKS
    'fn_hr_onboarding_task_set_status',
    'fn_pdks_geo_punch',
    'fn_work_geo_session',
    // PMS alarm aksiyonları
    'fn_pms_alarm_acknowledge',
    'fn_pms_alarm_reset',
    'fn_pms_alarm_inhibit',
    // Workflow onay/red
    'fn_workflow_approval_decide',
  };

  /// Bilinen offline-insert tabloları (RLS zaten sunucuda geçerlidir; bu
  /// liste istemci tarafında keyfi hedefleri keser).
  static const Set<String> defaultAllowedTables = {
    'comments',
    'attendance_records',
    'leave_requests',
    'calendar_events',
    'todo_items',
    'work_requests',
  };

  /// Insert tables where the client names the row ([ClientRowId]): the
  /// request id is sent as `id`, a second send hitting the primary key counts
  /// as done. Verified in the database per table (2026-12-03): `id` uuid
  /// primary key with a default, `authenticated` may insert it, no BEFORE
  /// INSERT trigger rewrites it. Every table of [defaultAllowedTables] passes;
  /// a table that fails any of these stays out of this set.
  static const Set<String> defaultClientIdTables = {
    'comments',
    'attendance_records',
    'leave_requests',
    'calendar_events',
    'todo_items',
    'work_requests',
  };

  /// Calls [fn] with the queued parameters, plus the write's request id for
  /// the functions that take one.
  ///
  /// A server that does not know the parameter yet (the migration is applied
  /// independently of the app release) answers `PGRST202`; the same call is
  /// then sent once more without it — the write goes through as before the
  /// parameter existed, only without duplicate protection.
  Future<dynamic> _callRpc(String fn, PendingOperation op) async {
    final params = op.rpcParams;
    final idParam = _requestIdParams[fn];
    final requestId = op.clientRequestId;
    if (idParam == null || requestId == null || params.containsKey(idParam)) {
      return _client.rpc<dynamic>(fn, params: params);
    }
    try {
      return await _client
          .rpc<dynamic>(fn, params: {...params, idParam: requestId});
    } on PostgrestException catch (e) {
      if (e.code != _noSuchFunction) rethrow;
      Logger.warning(
          'RPC "$fn" does not take $idParam yet; sent without it (${op.id})');
      return _client.rpc<dynamic>(fn, params: params);
    }
  }

  /// Bu dispatcher'ın verilen işlemi işleyip işleyemeyeceği (tip bazlı).
  bool canDispatch(PendingOperation op) =>
      op.type == PendingOperationType.genericRpc ||
      op.type == PendingOperationType.tableInsert;

  /// İşlemi uygun Supabase çağrısına map eder. [OperationHandler] olarak
  /// doğrudan [OfflineSyncService.registerDefaultHandler]'a verilebilir.
  Future<bool> dispatch(PendingOperation op) async {
    switch (op.type) {
      case PendingOperationType.genericRpc:
        final fn = op.rpcFunction;
        if (fn == null || fn.isEmpty) {
          Logger.warning('genericRpc replay: fonksiyon adı yok (${op.id})');
          return false;
        }
        if (!_allowedRpcFunctions.contains(fn)) {
          Logger.warning(
              'genericRpc replay REJECTED: "$fn" not on the allow-list (${op.id})');
          return false;
        }
        final dynamic res;
        try {
          res = await _callRpc(fn, op);
        } on PostgrestException catch (e) {
          // `client_request_id_conflict` (23505) and any other unique
          // violation: the server holds a conflicting row; retrying cannot help.
          final refused = ClientRowId.rejectionFor(e);
          if (refused != null) throw refused;
          // The week was submitted or approved meanwhile.
          if (PpmTimesheetErrors.isLocked(e)) {
            throw OfflineWriteRejected(
              OperationRejection.periodLocked,
              messageKey: PpmTimesheetErrors.lockedKey,
              fallback: PpmTimesheetErrors.lockedFallback,
              detail: e.toString(),
            );
          }
          rethrow;
        }
        // fn_pdks_geo_punch answers a locked month in its body, not with an
        // error: turn it into the same 55000 the lock trigger raises so the
        // queue drops it and tells the user instead of reporting success.
        if (res is Map &&
            res['ok'] == false &&
            res['error'] == 'period_locked') {
          throw const PostgrestException(
              message: 'period_locked', code: '55000');
        }
        Logger.debug('Replayed RPC: $fn (${op.id})');
        return true;

      case PendingOperationType.tableInsert:
        final table = op.tableName;
        if (table == null || table.isEmpty) {
          Logger.warning('tableInsert replay: tablo adı yok (${op.id})');
          return false;
        }
        if (!_allowedTables.contains(table)) {
          Logger.warning(
              'tableInsert replay REJECTED: "$table" not on the allow-list (${op.id})');
          return false;
        }
        if (_clientIdTables.contains(table)) {
          final row = ClientRowId.withId(op.insertRow, op);
          await ClientRowId.insertOnce(
            () async {
              await _client.from(table).insert(row);
            },
            what: '$table (${op.id})',
            sameRowConstraints:
                table == 'attendance_records' ? ClientRowId.punchSameRow : const {},
          );
        } else {
          await _client.from(table).insert(op.insertRow);
        }
        Logger.debug('Replayed INSERT: $table (${op.id})');
        return true;

      case PendingOperationType.create:
      case PendingOperationType.update:
      case PendingOperationType.delete:
        // Entity-CRUD fiilleri entity handler'larına aittir; dispatcher
        // devralmaz (kuyrukta kalır → uygun handler kaydedilince işlenir).
        Logger.debug(
            'SupabaseReplayDispatcher: ${op.type.value} desteklenmiyor (${op.entityType})');
        return false;
    }
  }
}
