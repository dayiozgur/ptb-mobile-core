import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import '../di/service_locator.dart';
import '../errors/access_errors.dart';
import '../errors/entitlement_errors.dart';
import '../hr/pdks_errors.dart';
import '../localization/localization_service.dart';
import '../storage/hive_encryption.dart';
import '../utils/logger.dart';
import 'connection_error.dart';
import 'connectivity_service.dart';
import 'held_writes.dart' show isFinalRefusal;
import 'queue_owner.dart';
import '../localization/translate_or.dart';

/// Bekleyen işlem türü
///
/// [create]/[update]/[delete] klasik entity-CRUD fiilleridir; hangi Supabase
/// çağrısına karşılık geldiğini o entity'nin handler'ı bilir.
///
/// [genericRpc] ve [tableInsert] ise FORM-SUBMIT DIŞI generic write akışları
/// içindir (durum-değişimi, worklog, aktivite-log, onay/red gibi). Bunlar
/// entity handler'ına ihtiyaç duymadan, taşıdıkları payload'la doğrudan bir
/// RPC ya da tablo-insert'e map edilebilir ([SupabaseReplayDispatcher]).
enum PendingOperationType {
  create('CREATE'),
  update('UPDATE'),
  delete('DELETE'),
  genericRpc('RPC'),
  tableInsert('INSERT');

  final String value;
  const PendingOperationType(this.value);

  static PendingOperationType? fromString(String? value) {
    if (value == null) return null;
    return PendingOperationType.values.cast<PendingOperationType?>().firstWhere(
          (e) => e?.value == value,
          orElse: () => null,
        );
  }
}

/// Bekleyen işlem durumu
enum PendingOperationStatus {
  pending('PENDING'),
  processing('PROCESSING'),
  completed('COMPLETED'),
  failed('FAILED'),

  /// The server refused it for good. Never sent again; it stays on the device
  /// only until the person has seen what was typed
  /// ([OfflineSyncService.dismissRejection]).
  refused('REFUSED');

  final String value;
  const PendingOperationStatus(this.value);

  static PendingOperationStatus? fromString(String? value) {
    if (value == null) return null;
    return PendingOperationStatus.values
        .cast<PendingOperationStatus?>()
        .firstWhere(
          (e) => e?.value == value,
          orElse: () => null,
        );
  }
}

/// Bekleyen işlem modeli
class PendingOperation {
  /// [genericRpc] payload'unda RPC fonksiyon adının tutulduğu anahtar.
  static const String kRpcFn = 'fn';

  /// [genericRpc] payload'unda RPC parametre map'inin tutulduğu anahtar.
  static const String kRpcParams = 'params';

  /// [tableInsert] payload'unda hedef tablo adının tutulduğu anahtar.
  static const String kTable = 'table';

  /// [tableInsert] payload'unda insert edilecek satırın tutulduğu anahtar.
  static const String kRow = 'row';

  final String id;
  final PendingOperationType type;
  final String entityType;
  final String? entityId;
  final Map<String, dynamic> data;
  final DateTime createdAt;
  final int retryCount;
  final String? lastError;

  /// İdempotency anahtarı (opsiyonel). Aynı yazma iki kez kuyruğa girse/replay
  /// edilse bile sunucu tarafında tekilleştirilebilmesi için taşınır. Serialize
  /// formatı geriye-uyumludur: eski kayıtlarda alan yoksa `null` kalır.
  final String? idempotencyKey;

  /// Earliest time of the next automatic attempt after a failure (back-off).
  /// Null = may be tried at once. A reconnect and an explicit "send now"
  /// ignore it. Old records have no such field (`null`).
  final DateTime? nextAttemptAt;

  /// User who queued this write (`auth.users.id`). The queue sends a write
  /// only while the same user is signed in; another user's writes are held
  /// (neither sent nor deleted) until that user signs in again. `null` =
  /// queued by an older build (no owner): see
  /// [OfflineSyncService.bindCurrentOwner] for how such writes are adopted.
  final String? ownerUserId;

  /// Tenant that was active when the write was queued. When set, the write
  /// is sent only while that tenant is active (a write never crosses into
  /// another tenant of the same user). `null` = no tenant was known.
  final String? ownerTenantId;

  /// Writes of one chain (a record: `fixflow:ticket:<id>`) are sent strictly
  /// in the order they were made: while one of them waits, is backed off or
  /// has given up, the later ones wait behind it and lose no attempt. A write
  /// the server refuses leaves the chain; the next ones go on, each judged by
  /// the server. `null` = independent of every other write.
  final String? chain;

  /// What the person typed, in words. When the server refuses the write for
  /// good, the notice shows this text, to be copied: it is not lost.
  final String? typed;

  PendingOperationStatus status;

  PendingOperation({
    required this.id,
    required this.type,
    required this.entityType,
    this.entityId,
    required this.data,
    required this.createdAt,
    this.retryCount = 0,
    this.lastError,
    this.idempotencyKey,
    this.nextAttemptAt,
    this.ownerUserId,
    this.ownerTenantId,
    this.chain,
    this.typed,
    this.status = PendingOperationStatus.pending,
  });

  /// FORM-SUBMIT DIŞI generic bir RPC yazımını ([genericRpc]) kuyruğa uygun
  /// biçimde kurar. `entityType` doğal olarak fonksiyon adıdır; böylece istenirse
  /// fonksiyon-bazlı bir handler da kayıtlıysa yine eşleşir.
  factory PendingOperation.rpc({
    required String id,
    required String function,
    Map<String, dynamic>? params,
    required DateTime createdAt,
    String? entityId,
    String? idempotencyKey,
    int retryCount = 0,
    String? lastError,
    PendingOperationStatus status = PendingOperationStatus.pending,
  }) {
    return PendingOperation(
      id: id,
      type: PendingOperationType.genericRpc,
      entityType: function,
      entityId: entityId,
      data: {kRpcFn: function, kRpcParams: params ?? <String, dynamic>{}},
      createdAt: createdAt,
      idempotencyKey: idempotencyKey,
      retryCount: retryCount,
      lastError: lastError,
      status: status,
    );
  }

  /// FORM-SUBMIT DIŞI generic bir tablo-insert yazımını ([tableInsert]) kuyruğa
  /// uygun biçimde kurar. `entityType` doğal olarak tablo adıdır.
  factory PendingOperation.tableInsert({
    required String id,
    required String table,
    required Map<String, dynamic> row,
    required DateTime createdAt,
    String? entityId,
    String? idempotencyKey,
    int retryCount = 0,
    String? lastError,
    PendingOperationStatus status = PendingOperationStatus.pending,
  }) {
    return PendingOperation(
      id: id,
      type: PendingOperationType.tableInsert,
      entityType: table,
      entityId: entityId,
      data: {kTable: table, kRow: row},
      createdAt: createdAt,
      idempotencyKey: idempotencyKey,
      retryCount: retryCount,
      lastError: lastError,
      status: status,
    );
  }

  factory PendingOperation.fromJson(Map<String, dynamic> json) {
    return PendingOperation(
      id: json['id'] as String,
      type: PendingOperationType.fromString(json['type'] as String?) ??
          PendingOperationType.create,
      entityType: json['entity_type'] as String,
      entityId: json['entity_id'] as String?,
      data: json['data'] as Map<String, dynamic>? ?? {},
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'] as String)
          : DateTime.now(),
      retryCount: json['retry_count'] as int? ?? 0,
      lastError: json['last_error'] as String?,
      idempotencyKey: json['idempotency_key'] as String?,
      nextAttemptAt: json['next_attempt_at'] is String
          ? DateTime.tryParse(json['next_attempt_at'] as String)
          : null,
      ownerUserId: _nonEmpty(json['owner_user_id']),
      ownerTenantId: _nonEmpty(json['owner_tenant_id']),
      chain: _nonEmpty(json['chain']),
      typed: _nonEmpty(json['typed']),
      status: PendingOperationStatus.fromString(json['status'] as String?) ??
          PendingOperationStatus.pending,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.value,
        'entity_type': entityType,
        'entity_id': entityId,
        'data': data,
        'created_at': createdAt.toIso8601String(),
        'retry_count': retryCount,
        'last_error': lastError,
        'idempotency_key': idempotencyKey,
        'next_attempt_at': nextAttemptAt?.toIso8601String(),
        'owner_user_id': ownerUserId,
        'owner_tenant_id': ownerTenantId,
        'chain': chain,
        'typed': typed,
        'status': status.value,
      };

  static String? _nonEmpty(Object? v) =>
      v is String && v.trim().isNotEmpty ? v : null;

  // --- Generic-write payload okuyucuları (tipe göre güvenli) ---

  static final RegExp _uuid = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      caseSensitive: false);

  /// The id this write is sent under on every attempt, so the server applies
  /// it once: [idempotencyKey] when it is a uuid (the queue generates one for
  /// every write), else `null` (a caller-chosen key that is not a uuid, or a
  /// record queued by an older build). How each write uses it:
  ///  * a row insert sends it as the row's `id` — a second send hits the
  ///    primary key;
  ///  * an RPC that declares a request-id parameter gets it there
  ///    ([SupabaseReplayDispatcher.requestIdParams]);
  ///  * the `status-transition` function gets it as `clientRequestId`.
  String? get clientRequestId {
    final key = idempotencyKey;
    return key != null && _uuid.hasMatch(key) ? key.toLowerCase() : null;
  }

  /// [genericRpc] için çağrılacak RPC fonksiyon adı (aksi tipte `null`).
  String? get rpcFunction =>
      type == PendingOperationType.genericRpc ? data[kRpcFn] as String? : null;

  /// [genericRpc] için RPC parametreleri (yoksa boş map).
  Map<String, dynamic> get rpcParams =>
      (data[kRpcParams] as Map?)?.cast<String, dynamic>() ??
      const <String, dynamic>{};

  /// [tableInsert] için hedef tablo adı (aksi tipte `null`).
  String? get tableName =>
      type == PendingOperationType.tableInsert ? data[kTable] as String? : null;

  /// [tableInsert] için insert edilecek satır (yoksa boş map).
  Map<String, dynamic> get insertRow =>
      (data[kRow] as Map?)?.cast<String, dynamic>() ??
      const <String, dynamic>{};

  PendingOperation copyWith({
    String? id,
    PendingOperationType? type,
    String? entityType,
    String? entityId,
    Map<String, dynamic>? data,
    DateTime? createdAt,
    int? retryCount,
    String? lastError,
    String? idempotencyKey,
    DateTime? nextAttemptAt,
    bool clearNextAttempt = false,
    String? ownerUserId,
    String? ownerTenantId,
    PendingOperationStatus? status,
  }) {
    return PendingOperation(
      ownerUserId: ownerUserId ?? this.ownerUserId,
      ownerTenantId: ownerTenantId ?? this.ownerTenantId,
      chain: chain,
      typed: typed,
      nextAttemptAt:
          clearNextAttempt ? null : (nextAttemptAt ?? this.nextAttemptAt),
      id: id ?? this.id,
      type: type ?? this.type,
      entityType: entityType ?? this.entityType,
      entityId: entityId ?? this.entityId,
      data: data ?? this.data,
      createdAt: createdAt ?? this.createdAt,
      retryCount: retryCount ?? this.retryCount,
      lastError: lastError ?? this.lastError,
      idempotencyKey: idempotencyKey ?? this.idempotencyKey,
      status: status ?? this.status,
    );
  }
}

/// Why the server refused a queued write for good.
enum OperationRejection {
  /// The attendance month is locked for payroll (`55000` / `period_locked`).
  periodLocked,

  /// The caller is not allowed (`42501`, RLS, 403).
  denied,

  /// The record changed on the server while the write waited (someone else
  /// moved it): the server refused to apply the change on top of theirs.
  conflict,

  /// The server's own validation refused the request (not a valid change any
  /// more, a required field is missing, the record is gone).
  invalid,
}

/// Thrown by a replay handler when the SERVER refused a queued write for good
/// — a retry can never succeed. The queue removes the write and tells the
/// person once ([OfflineSyncService.operationRejectedStream]).
///
/// [messageKey] / [fallback] / [params] are the notice's text (keyword key,
/// English fallback, `{{name}}` values).
class OfflineWriteRejected implements Exception {
  final OperationRejection reason;
  final String? messageKey;
  final String? fallback;
  final Map<String, Object?> params;

  /// The server's code / text, for the log only.
  final String? detail;

  const OfflineWriteRejected(
    this.reason, {
    this.messageKey,
    this.fallback,
    this.params = const {},
    this.detail,
  });

  @override
  String toString() =>
      'OfflineWriteRejected(${reason.name}${detail == null ? '' : ', $detail'})';
}

/// A queued write the server refused permanently. It has been REMOVED from
/// the queue (retrying can never succeed); the UI tells the user once.
class RejectedOperation {
  final PendingOperation operation;
  final OperationRejection reason;

  /// The handler's own notice (null → the reason's general one).
  final String? messageKey;
  final String? fallback;
  final Map<String, Object?> params;

  const RejectedOperation(
    this.operation,
    this.reason, {
    this.messageKey,
    this.fallback,
    this.params = const {},
  });

  /// What the person had typed (null: the write says nothing of its own). The
  /// refused write is kept until [OfflineSyncService.dismissRejection].
  String? get typed => operation.typed;

  static const String _stored = 'refusal';

  /// How a refused write is kept on the device.
  Map<String, dynamic> _toJson() => {
        ...operation.copyWith(status: PendingOperationStatus.refused).toJson(),
        _stored: {
          'reason': reason.name,
          'message_key': messageKey,
          'fallback': fallback,
          'params': params.map((k, v) => MapEntry(k, v?.toString())),
        },
      };

  static RejectedOperation _fromJson(Map<String, dynamic> json) {
    final r = (json[_stored] as Map?) ?? const {};
    return RejectedOperation(
      PendingOperation.fromJson(json),
      OperationRejection.values.asNameMap()[r['reason']] ??
          OperationRejection.invalid,
      messageKey: r['message_key'] as String?,
      fallback: r['fallback'] as String?,
      params: Map<String, Object?>.from((r['params'] as Map?) ?? const {}),
    );
  }

  /// Keyword keys of the one-line notice.
  static const String periodLockedKey = 'offline.rejected.period_locked';
  static const String deniedKey = 'offline.rejected.denied';
  static const String conflictKey = 'offline.rejected.conflict';
  static const String invalidKey = 'offline.rejected.invalid';

  /// A queued write to a record that is locked in its status
  /// (`record_locked:` / `ERR_RECORD_LOCKED`) — reason [OperationRejection.denied].
  static const String recordLockedKey = 'offline.rejected.record_locked';
  static const String recordLockedFallback =
      'A change saved while offline was not applied: the record is locked in its status.';

  /// A queued write that touched a field the person may not change
  /// (`field_write_forbidden:` / `ERR_FIELD_FORBIDDEN`).
  static const String fieldForbiddenKey = 'offline.rejected.field_forbidden';
  static const String fieldForbiddenFallback =
      'A change saved while offline was not applied: it touched a field you may not change.';

  /// Translated notice for the user (built-in tr / en / de fallbacks).
  String get message {
    final String key;
    final String text;
    if (messageKey != null) {
      key = messageKey!;
      text = fallback ?? _general(reason).$2;
    } else {
      (key, text) = _general(reason);
    }
    var out = text;
    if (sl.isRegistered<LocalizationService>()) {
      final v = sl<LocalizationService>().translate(key);
      if (v.isNotEmpty && v != key) out = v;
    }
    params.forEach((k, v) {
      out = out.replaceAll('{{$k}}', '${v ?? ''}').replaceAll('{$k}', '${v ?? ''}');
    });
    return out;
  }

  static (String, String) _general(OperationRejection reason) {
    switch (reason) {
      case OperationRejection.periodLocked:
        return (
          periodLockedKey,
          'An entry saved while offline was not sent: the month is locked for payroll.'
        );
      case OperationRejection.denied:
        return (
          deniedKey,
          'An entry saved while offline was refused by the server (no permission) and discarded.'
        );
      case OperationRejection.conflict:
        return (
          conflictKey,
          'A change saved while offline was not applied: the record was changed by someone else in the meantime.'
        );
      case OperationRejection.invalid:
        return (
          invalidKey,
          'A change saved while offline was refused by the server and discarded.'
        );
    }
  }
}

enum _OpResult { ok, failed, rejected }

/// İşlem handler tipi
typedef OperationHandler = Future<bool> Function(PendingOperation operation);

/// Offline senkronizasyon servisi
///
/// Offline durumda yapılan işlemleri kuyruğa alır ve
/// online olunca senkronize eder.
///
/// Örnek kullanım:
/// ```dart
/// final syncService = OfflineSyncService(
///   connectivityService: connectivityService,
/// );
/// await syncService.initialize();
///
/// // Handler kaydet
/// syncService.registerHandler('unit', (op) async {
///   if (op.type == PendingOperationType.create) {
///     await unitService.createUnit(...);
///   }
///   return true;
/// });
///
/// // İşlem ekle
/// await syncService.addOperation(
///   type: PendingOperationType.create,
///   entityType: 'unit',
///   data: {'name': 'Test Unit'},
/// );
/// ```
class OfflineSyncService {
  final ConnectivityService _connectivityService;

  static const String _boxName = 'ptb_pending_operations';
  static const int _maxRetries = 3;

  Box<String>? _box;
  bool _isInitialized = false;
  bool _isSyncing = false;

  /// A write was added while a sync was running over an older list.
  bool _addedWhileSyncing = false;
  StreamSubscription? _connectivitySubscription;

  // Handler'lar (entity type -> handler)
  final Map<String, OperationHandler> _handlers = {};

  // entityType için özel handler bulunamazsa devreye giren yedek handler.
  // FORM-SUBMIT DIŞI generic write akışları (genericRpc/tableInsert) için tek
  // bir dispatcher'ı (ör. SupabaseReplayDispatcher.dispatch) buraya bağlamak
  // yeterlidir; her fonksiyon/tablo için ayrı handler kaydına gerek kalmaz.
  OperationHandler? _defaultHandler;
  bool Function(PendingOperation op)? _defaultAccepts;

  // Lisans reddi (entitlement) nedeniyle kuyruk duraklatıldıysa o durum; null =
  // çalışıyor. Lisans reddi KALICI bir hatadır: retry harcanmaz, işlem
  // dead-letter'a düşmez; erişim tekrar `full` olunca kuyruk devam eder.
  LicenseAccessState? _entitlementPause;
  final _entitlementPauseController =
      StreamController<LicenseAccessState?>.broadcast();

  // Stream controllers
  final _syncProgressController = StreamController<SyncProgress>.broadcast();
  final _operationAddedController =
      StreamController<PendingOperation>.broadcast();
  final _operationCompletedController =
      StreamController<PendingOperation>.broadcast();
  final _operationFailedController =
      StreamController<PendingOperation>.broadcast();
  final _operationRejectedController =
      StreamController<RejectedOperation>.broadcast();

  // Rejections not yet shown to the user (a sync can run before any screen
  // listens — e.g. at start-up). Drained by [takeUnseenRejections].
  final List<RejectedOperation> _unseenRejections = [];

  /// Wait before the next AUTOMATIC attempt of a failed write: [backoffBase]
  /// after the first failure, doubled after each further one, at most
  /// [backoffMax]. A reconnect and an explicit [syncPendingOperations] do not
  /// wait.
  final Duration backoffBase;
  final Duration backoffMax;
  final DateTime Function() _clock;
  Timer? _retryTimer;
  bool _disposed = false;

  /// Writes still waiting to be sent (dead-lettered ones included) — what
  /// the "pending" indicator shows.
  final ValueNotifier<int> _pendingCount = ValueNotifier<int>(0);

  /// Signed-in user + tenant (null = nobody). When given, the queue is
  /// OWNED: every write is stamped with its creator and only the signed-in
  /// creator's writes are listed, counted and sent; other users' writes are
  /// held (never sent, never deleted). Without it (unit tests, hosts that do
  /// not wire auth) the queue behaves as before: one shared queue.
  final QueueOwnerResolver? _currentOwner;
  final QueueOwnerMemory _ownerMemory;

  OfflineSyncService({
    required ConnectivityService connectivityService,
    this.backoffBase = const Duration(seconds: 15),
    this.backoffMax = const Duration(minutes: 5),
    DateTime Function()? clock,
    QueueOwnerResolver? currentOwner,
    QueueOwnerMemory? ownerMemory,
  })  : _connectivityService = connectivityService,
        _clock = clock ?? DateTime.now,
        _currentOwner = currentOwner,
        _ownerMemory = ownerMemory ?? InMemoryQueueOwnerMemory();

  // ============================================
  // GETTERS
  // ============================================

  /// Başlatıldı mı?
  bool get isInitialized => _isInitialized;

  /// Senkronizasyon devam ediyor mu?
  bool get isSyncing => _isSyncing;

  /// Bekleyen işlem sayısı (yalnız oturumdaki kullanıcının yazımları).
  Future<int> get pendingCount async {
    final operations = await getPendingOperations();
    return operations.length;
  }

  /// Is the queue owned (writes carry and are filtered by their creator)?
  bool get enforcesOwnership => _currentOwner != null;

  /// Writes waiting for ANOTHER user (or of unknown owner) — held: not sent,
  /// not listed, not deleted. Always 0 when ownership is not enforced.
  Future<int> get heldCount async {
    if (!enforcesOwnership) return 0;
    _ensureInitialized();
    return (await _readAll())
        .where((op) => _isWaiting(op) && !_isMine(op))
        .length;
  }

  /// How long another account's held writes are kept before they are dropped
  /// (PM decision 2026-12-05). Counted from each write's `created_at`.
  static const Duration foreignRetention = Duration(days: 30);

  /// Writes waiting for ANOTHER account (a different user, or no known owner)
  /// than the one signed in now. Never sent. Expired ones (older than
  /// [foreignRetention]) are dropped first. 0 when ownership is not enforced
  /// or nobody is signed in. A user's own writes of another tenant do not count.
  Future<int> get foreignHeldCount async {
    if (!enforcesOwnership) return 0;
    _ensureInitialized();
    await purgeExpiredForeign();
    return (await _readAll()).where(_isForeign).length;
  }

  /// Drop another account's writes older than [foreignRetention]; returns how
  /// many were dropped. The signed-in user's own writes are never touched.
  Future<int> purgeExpiredForeign() async {
    if (!enforcesOwnership || !_isInitialized || _box == null) return 0;
    final cutoff = _clock().subtract(foreignRetention);
    var dropped = 0;
    for (final op in await _readAll()) {
      if (_isForeign(op) && op.createdAt.isBefore(cutoff)) {
        await _box!.delete(op.id);
        dropped++;
      }
    }
    if (dropped > 0) {
      Logger.info('Offline queue: $dropped write(s) of another account expired');
    }
    return dropped;
  }

  /// Delete every write that waits for another account (the user confirmed).
  /// Returns how many were deleted; the signed-in user's own writes stay.
  Future<int> discardForeign() async {
    if (!enforcesOwnership) return 0;
    _ensureInitialized();
    var removed = 0;
    for (final op in await _readAll()) {
      if (_isForeign(op)) {
        await _box!.delete(op.id);
        removed++;
      }
    }
    await _refreshPending();
    return removed;
  }

  /// Number of writes waiting in the queue, kept current (add / sent /
  /// refused / discarded). Listen to it for a visible "pending" indicator.
  ValueListenable<int> get pendingCountListenable => _pendingCount;

  /// The retry limit after which a write is no longer tried automatically.
  static int get maxRetries => _maxRetries;

  /// Kuyruk lisans reddi nedeniyle duraklatıldı mı?
  bool get isPausedForEntitlement => _entitlementPause != null;

  /// Duraklatmaya neden olan lisans durumu (duraklatılmadıysa null).
  LicenseAccessState? get entitlementPause => _entitlementPause;

  /// Lisans-duraklatma değişiklikleri (null = devam ediyor).
  Stream<LicenseAccessState?> get entitlementPauseStream =>
      _entitlementPauseController.stream;

  /// Senkronizasyon ilerleme stream'i
  Stream<SyncProgress> get syncProgressStream => _syncProgressController.stream;

  /// İşlem eklendi stream'i
  Stream<PendingOperation> get operationAddedStream =>
      _operationAddedController.stream;

  /// İşlem tamamlandı stream'i
  Stream<PendingOperation> get operationCompletedStream =>
      _operationCompletedController.stream;

  /// İşlem başarısız stream'i
  Stream<PendingOperation> get operationFailedStream =>
      _operationFailedController.stream;

  /// Writes the server refused for good (locked month / not allowed). They
  /// are already removed from the queue. A listener that shows a rejection
  /// should also call [takeUnseenRejections] to mark it as seen.
  Stream<RejectedOperation> get operationRejectedStream =>
      _operationRejectedController.stream;

  /// Rejections of the signed-in person that no screen has shown yet; each is
  /// given once. One that carries what the person typed
  /// ([RejectedOperation.typed]) stays on the device until
  /// [dismissRejection]: an app that is closed before it was read says it
  /// again at the next start.
  List<RejectedOperation> takeUnseenRejections() {
    final mine =
        _unseenRejections.where((r) => _isMine(r.operation)).toList();
    _unseenRejections.removeWhere(mine.contains);
    return mine;
  }

  /// The person has read the notice (and copied what was typed).
  Future<void> dismissRejection(String operationId) async {
    _ensureInitialized();
    await _box!.delete(operationId);
  }

  /// Refusals an earlier run of the app kept. Those older than
  /// [foreignRetention] are dropped.
  Future<void> _loadRejections() async {
    final cutoff = _clock().subtract(foreignRetention);
    final kept = <RejectedOperation>[];
    for (final key in _box!.keys.toList()) {
      try {
        final json = jsonDecode(_box!.get(key)!) as Map<String, dynamic>;
        if (json['status'] != PendingOperationStatus.refused.value) continue;
        final r = RejectedOperation._fromJson(json);
        if (r.operation.createdAt.isBefore(cutoff)) {
          await _box!.delete(key);
        } else {
          kept.add(r);
        }
      } catch (_) {/* not a readable record: left alone */}
    }
    kept.sort((a, b) => a.operation.createdAt.compareTo(b.operation.createdAt));
    _unseenRejections
      ..clear()
      ..addAll(kept);
  }

  // ============================================
  // INITIALIZATION
  // ============================================

  /// Servisi başlat
  Future<void> initialize() async {
    if (_isInitialized) return;

    try {
      // Kuyruk AES-256 şifreli açılır (anahtar Keychain/Keystore'da) —
      // bekleyen yazımlar (PDKS punch, izin, yorum...) PII taşıyabilir.
      _box = await HiveEncryption.openEncryptedBox<String>(_boxName);

      // Bağlantı değişikliklerini dinle
      _connectivitySubscription =
          _connectivityService.statusStream.listen((info) {
        if (info.isOnline && !_isSyncing && !isPausedForEntitlement) {
          Logger.info('Online olundu, senkronizasyon başlatılıyor...');
          syncPendingOperations();
        }
      });

      _isInitialized = true;
      _disposed = false;
      await _recoverInterrupted();
      await _loadRejections();
      await _refreshPending();

      // Online ise bekleyen işlemleri senkronize et
      if (_connectivityService.isOnline) {
        syncPendingOperations();
      }

      Logger.info('OfflineSyncService initialized');
    } catch (e) {
      Logger.error('Failed to initialize OfflineSyncService', e);
    }
  }

  // ============================================
  // HANDLER REGISTRATION
  // ============================================

  /// Entity türü için handler kaydet
  void registerHandler(String entityType, OperationHandler handler) {
    _handlers[entityType] = handler;
    Logger.debug('Handler registered for: $entityType');
  }

  /// Handler kaldır
  void unregisterHandler(String entityType) {
    _handlers.remove(entityType);
    Logger.debug('Handler unregistered for: $entityType');
  }

  /// entityType-bazlı handler bulunmadığında kullanılacak yedek handler'ı kaydet.
  ///
  /// Generic write akışlarını ([PendingOperationType.genericRpc] /
  /// [PendingOperationType.tableInsert]) tek noktadan replay etmek için idealdir.
  ///
  /// [accepts] = the operations it can send; any other one without a handler
  /// of its own keeps waiting and loses no attempt.
  void registerDefaultHandler(
    OperationHandler handler, {
    bool Function(PendingOperation op)? accepts,
  }) {
    _defaultHandler = handler;
    _defaultAccepts = accepts;
    Logger.debug('Default (fallback) handler registered');
  }

  /// Yedek handler'ı kaldır.
  void unregisterDefaultHandler() {
    _defaultHandler = null;
    _defaultAccepts = null;
    Logger.debug('Default (fallback) handler unregistered');
  }

  // ============================================
  // OPERATIONS MANAGEMENT
  // ============================================

  /// Bekleyen işlem ekle. [chain] / [typed]: see [PendingOperation.chain] and
  /// [PendingOperation.typed].
  Future<PendingOperation> addOperation({
    required PendingOperationType type,
    required String entityType,
    String? entityId,
    required Map<String, dynamic> data,
    String? idempotencyKey,
    String? chain,
    String? typed,
  }) async {
    _ensureInitialized();

    // Idempotent enqueue: the same key is queued once. A caller that retries
    // its own "save" (double tap, a screen rebuilt after a crash) gets the
    // write that is already waiting instead of a second one.
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      for (final existing in await getPendingOperations()) {
        if (existing.idempotencyKey == idempotencyKey) return existing;
      }
    }

    final owner = _currentOwner?.call();
    if (enforcesOwnership && owner == null) {
      // No session: the write cannot be attributed and will be held.
      Logger.warning('Offline write queued without a signed-in user; held');
    }
    // Two entries of one tick keep their order; in a chain also when the clock
    // of the phone was set back in between.
    var at = _clock();
    final waiting = [
      ...await getPendingOperations(),
      if (chain != null) ...await pendingInChain(chain),
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    for (final op in waiting) {
      if (op.createdAt.isAtSameMomentAs(at) ||
          (chain != null && op.chain == chain && op.createdAt.isAfter(at))) {
        at = op.createdAt.add(const Duration(microseconds: 1));
      }
    }
    final operation = PendingOperation(
      id: _generateId(),
      type: type,
      entityType: entityType,
      entityId: entityId,
      data: data,
      createdAt: at,
      chain: chain,
      typed: typed,
      ownerUserId: owner?.userId,
      ownerTenantId: owner?.tenantId,
      // Every queued write carries a client-generated key: the handler sends
      // it along where the server can use it, and a replay is recognisable.
      idempotencyKey: (idempotencyKey != null && idempotencyKey.isNotEmpty)
          ? idempotencyKey
          : const Uuid().v4(),
    );

    await _saveOperation(operation);
    await _refreshPending();
    _operationAddedController.add(operation);

    Logger.debug(
        'Operation added: ${operation.type.value} ${operation.entityType}');

    // Online ise hemen senkronize et (lisans-duraklatmada bekler). Writes
    // that failed a moment ago keep their back-off wait.
    if (_connectivityService.isOnline &&
        !_isSyncing &&
        !isPausedForEntitlement) {
      syncPendingOperations(dueOnly: true);
    } else if (_isSyncing) {
      _addedWhileSyncing = true;
    }

    return operation;
  }

  /// FORM-SUBMIT DIŞI generic bir RPC yazımını kuyruğa al.
  ///
  /// Durum-değişimi, worklog-logla, onay/red gibi akışlar için: replay sırasında
  /// [SupabaseReplayDispatcher] bunu `client.rpc(function, params: ...)` çağrısına
  /// map eder.
  Future<PendingOperation> enqueueRpc({
    required String function,
    Map<String, dynamic>? params,
    String? entityId,
    String? idempotencyKey,
  }) {
    return addOperation(
      type: PendingOperationType.genericRpc,
      entityType: function,
      entityId: entityId,
      data: {
        PendingOperation.kRpcFn: function,
        PendingOperation.kRpcParams: params ?? <String, dynamic>{},
      },
      idempotencyKey: idempotencyKey,
    );
  }

  /// FORM-SUBMIT DIŞI generic bir tablo-insert yazımını kuyruğa al.
  ///
  /// Aktivite-log gibi düz insert akışları için: replay sırasında
  /// [SupabaseReplayDispatcher] bunu `client.from(table).insert(row)` çağrısına
  /// map eder.
  Future<PendingOperation> enqueueTableInsert({
    required String table,
    required Map<String, dynamic> row,
    String? entityId,
    String? idempotencyKey,
  }) {
    return addOperation(
      type: PendingOperationType.tableInsert,
      entityType: table,
      entityId: entityId,
      data: {
        PendingOperation.kTable: table,
        PendingOperation.kRow: row,
      },
      idempotencyKey: idempotencyKey,
    );
  }

  /// Çevrimdışıysa yazımı kuyruğa alır ve `true` (kuyruğa alındı) döner.
  ///
  /// Çevrimiçiyse hiçbir şey kuyruğa EKLEMEZ ve `false` döner — çağıran taraf
  /// yazmayı doğrudan (online yolla) yapmalıdır. Böylece bir feature'ın gerçek
  /// write yolu, dosyasına dokunmadan, tek satırla offline-aware yapılabilir:
  ///
  /// ```dart
  /// final queued = await sync.enqueueIfOffline(
  ///   type: PendingOperationType.genericRpc,
  ///   entityType: 'fn_ppm_log_work',
  ///   data: {PendingOperation.kRpcFn: 'fn_ppm_log_work', PendingOperation.kRpcParams: params},
  /// );
  /// if (!queued) await supabase.rpc('fn_ppm_log_work', params: params);
  /// ```
  Future<bool> enqueueIfOffline({
    required PendingOperationType type,
    required String entityType,
    String? entityId,
    required Map<String, dynamic> data,
    String? idempotencyKey,
  }) async {
    if (_connectivityService.isOnline) return false;
    await addOperation(
      type: type,
      entityType: entityType,
      entityId: entityId,
      data: data,
      idempotencyKey: idempotencyKey,
    );
    return true;
  }

  /// Bekleyen işlemleri getir — the signed-in user's own writes only (when
  /// ownership is enforced); other users' writes are held and not listed.
  Future<List<PendingOperation>> getPendingOperations() async {
    _ensureInitialized();

    final operations =
        (await _readAll()).where((op) => _isWaiting(op) && _isMine(op)).toList();

    // Oluşturulma tarihine göre sırala
    operations.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return operations;
  }

  /// The signed-in person's writes of [chain] that are not done yet, in their
  /// order — the one that is being sent at this moment included.
  Future<List<PendingOperation>> pendingInChain(String chain) async {
    _ensureInitialized();
    return (await _readAll())
        .where((op) =>
            op.chain == chain &&
            (_isWaiting(op) || op.status == PendingOperationStatus.processing) &&
            _isMine(op))
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  /// Every write on this phone: of any person, waiting, being sent, or refused
  /// and not read yet. For housekeeping, never to be shown.
  Future<List<PendingOperation>> storedOperations() {
    _ensureInitialized();
    return _readAll();
  }

  /// Every stored record, any status and any owner.
  Future<List<PendingOperation>> _readAll() async {
    final operations = <PendingOperation>[];
    for (final key in _box!.keys) {
      final json = _box!.get(key);
      if (json != null) {
        try {
          final data = jsonDecode(json) as Map<String, dynamic>;
          operations.add(PendingOperation.fromJson(data));
        } catch (e) {
          Logger.warning('Failed to parse operation: $key', e);
        }
      }
    }
    return operations;
  }

  static bool _isWaiting(PendingOperation op) =>
      op.status == PendingOperationStatus.pending ||
      op.status == PendingOperationStatus.failed;

  /// May this write be listed / sent for the signed-in owner? Same user, and
  /// the same tenant when the write recorded one. Nobody signed in → no.
  bool _isMine(PendingOperation op) {
    final resolve = _currentOwner;
    if (resolve == null) return true;
    final owner = resolve();
    if (owner == null || op.ownerUserId == null) return false;
    if (op.ownerUserId != owner.userId) return false;
    final tenant = op.ownerTenantId;
    return tenant == null || tenant == owner.tenantId;
  }

  /// A waiting write that belongs to another account than the signed-in one.
  bool _isForeign(PendingOperation op) {
    final resolve = _currentOwner;
    if (resolve == null || !_isWaiting(op)) return false;
    final owner = resolve();
    if (owner == null) return false;
    return op.ownerUserId != owner.userId;
  }

  /// Tell the queue who is signed in now (after a sign-in, a restored
  /// session, a tenant switch). Remembers the user on the device, decides
  /// ONCE what happens to writes queued by an older build (no owner), then
  /// sends the user's waiting writes when online.
  ///
  /// Writes without an owner are adopted by this user only when this user is
  /// the last one who signed in on the device: the remembered user, or — on
  /// the first start after the upgrade, when nothing is remembered yet — the
  /// user whose stored session was restored ([restoredSession] = the session
  /// was still on the device, so that user was the last to sign in). A fresh
  /// sign-in with nothing remembered, or a different user, puts them on hold
  /// for good (never sent, never deleted). Never throws.
  Future<void> bindCurrentOwner({bool restoredSession = false}) async {
    final resolve = _currentOwner;
    if (resolve == null || !_isInitialized || _box == null) return;
    try {
      final owner = resolve();
      if (owner == null) return;
      final last = await _ownerMemory.lastUserId();
      if (!await _ownerMemory.legacyResolved()) {
        final candidate = last ?? (restoredSession ? owner.userId : null);
        final legacy =
            (await _readAll()).where((op) => op.ownerUserId == null).toList();
        if (legacy.isNotEmpty) {
          if (candidate == owner.userId) {
            for (final op in legacy) {
              await _saveOperation(op.copyWith(ownerUserId: owner.userId));
            }
            Logger.info('Offline queue: ${legacy.length} write(s) from an '
                'older build adopted by the last signed-in user');
          } else {
            Logger.warning('Offline queue: ${legacy.length} write(s) from an '
                'older build have no known owner; held');
          }
        }
        await _ownerMemory.markLegacyResolved();
      }
      if (last != owner.userId) await _ownerMemory.setLastUserId(owner.userId);
      await purgeExpiredForeign();
    } catch (e) {
      Logger.warning('Offline queue owner binding failed', e);
    }
    await _refreshPending();
    if (_connectivityService.isOnline &&
        !_isSyncing &&
        !isPausedForEntitlement) {
      unawaited(syncPendingOperations());
    }
  }

  /// Kalıcı başarısız (dead-letter) işlemleri getir.
  ///
  /// Retry sınırı ([_maxRetries]) aşıldıktan sonra bir işlem artık
  /// senkronizasyon döngüsünde denenmez ancak incelenebilmesi için kuyrukta
  /// tutulur. Bu getter o işlemleri döndürür.
  Future<List<PendingOperation>> getDeadLetteredOperations() async {
    final operations = await getPendingOperations();
    return operations.where((op) => op.retryCount >= _maxRetries).toList();
  }

  /// Queued writes about one record ([entityId]), optionally of one kind.
  Future<List<PendingOperation>> pendingFor(String entityId,
      {String? entityType}) async {
    final all = await getPendingOperations();
    return all
        .where((op) =>
            op.entityId == entityId &&
            (entityType == null || op.entityType == entityType))
        .toList();
  }

  /// "Try again" on a write that gave up (dead-lettered) or is waiting: its
  /// attempts start over and, when online, it is sent now.
  Future<void> retryOperation(String operationId) async {
    _ensureInitialized();
    final json = _box!.get(operationId);
    if (json == null) return;
    final op =
        PendingOperation.fromJson(jsonDecode(json) as Map<String, dynamic>);
    if (!_isMine(op)) return; // another user's write: held, untouched
    await _saveOperation(op.copyWith(
      retryCount: 0,
      status: PendingOperationStatus.pending,
      clearNextAttempt: true,
    ));
    await _refreshPending();
    if (_connectivityService.isOnline &&
        !_isSyncing &&
        !isPausedForEntitlement) {
      await syncPendingOperations();
    }
  }

  /// İşlem sil — only the signed-in user's own write; another user's held
  /// write is never deleted from this device's session.
  Future<void> removeOperation(String operationId) async {
    _ensureInitialized();
    final json = _box!.get(operationId);
    if (json != null && enforcesOwnership) {
      try {
        final op = PendingOperation.fromJson(
            jsonDecode(json) as Map<String, dynamic>);
        if (!_isMine(op)) {
          Logger.warning('Not removing another user\'s queued write');
          return;
        }
      } catch (_) {/* unreadable record: may be removed */}
    }
    await _box!.delete(operationId);
    await _refreshPending();
    Logger.debug('Operation removed: $operationId');
    // What waited behind it may go now.
    if (_connectivityService.isOnline &&
        !_isSyncing &&
        !isPausedForEntitlement) {
      unawaited(syncPendingOperations(dueOnly: true));
    }
  }

  /// Tüm bekleyen işlemleri temizle. With ownership: the signed-in user's
  /// writes only (other users' held writes stay). Refusals they have not read
  /// yet go too.
  Future<void> clearAllOperations() async {
    _ensureInitialized();
    for (final r in takeUnseenRejections()) {
      await _box!.delete(r.operation.id);
    }
    if (!enforcesOwnership) {
      await _box!.clear();
    } else {
      for (final op in await _readAll()) {
        if (_isMine(op)) await _box!.delete(op.id);
      }
    }
    await _refreshPending();
    Logger.info('Pending operations cleared');
  }

  // ============================================
  // SYNCHRONIZATION
  // ============================================

  /// Bekleyen işlemleri senkronize et.
  ///
  /// [dueOnly] = honour the back-off: writes whose next attempt is still in
  /// the future are left alone (the automatic paths: the retry timer and the
  /// sync a new write triggers). The default (a reconnect, "send now") tries
  /// everything that has attempts left.
  Future<SyncResult> syncPendingOperations({bool dueOnly = false}) async {
    if (_isSyncing) {
      return SyncResult(
        success: false,
        message: 'Senkronizasyon zaten devam ediyor',
        processed: 0,
        failed: 0,
      );
    }

    if (!_connectivityService.isOnline) {
      return SyncResult(
        success: false,
        message: 'Offline durumda',
        processed: 0,
        failed: 0,
      );
    }

    if (isPausedForEntitlement) {
      return SyncResult(
        success: false,
        message: tOr('mobile.connectivity.paused_because_of_the_license', 'Paused because of the license'),
        processed: 0,
        failed: 0,
        pausedForEntitlement: true,
      );
    }

    _isSyncing = true;
    _addedWhileSyncing = false;
    int processed = 0;
    int failed = 0;
    int rejected = 0;

    try {
      // Dead-letter: retry sınırını aşan işlemleri döngü dışında tut. Böylece
      // kalıcı başarısız bir işlem her senkronizasyonda sonsuza dek yeniden
      // denenmez; kuyrukta kalır (getDeadLetteredOperations ile incelenebilir).
      final now = _clock();
      // Chains with a write that did not go through: what comes after it waits.
      final blocked = <String>{};
      final operations = <PendingOperation>[];
      for (final op in await getPendingOperations()) {
        final due = op.retryCount < _maxRetries &&
            (!dueOnly ||
                op.nextAttemptAt == null ||
                !op.nextAttemptAt!.isAfter(now));
        if (due && !blocked.contains(op.chain)) {
          operations.add(op);
        } else if (op.chain case final chain?) {
          blocked.add(chain);
        }
      }

      if (operations.isEmpty) {
        return SyncResult(
          success: true,
          message: tOr('mobile.connectivity.no_pending_operations', 'No pending operations'),
          processed: 0,
          failed: 0,
        );
      }

      Logger.info('Syncing ${operations.length} pending operations...');
      blocked.clear();

      for (int i = 0; i < operations.length; i++) {
        final operation = operations[i];

        // The signed-in user may have changed while this sync runs (sign-out,
        // another user signed in): never send a write under someone else's
        // session. It stays held for its owner.
        if (!_isMine(operation)) continue;
        if (blocked.contains(operation.chain)) continue;

        // İlerleme bildir
        _syncProgressController.add(SyncProgress(
          current: i + 1,
          total: operations.length,
          currentOperation: operation,
        ));

        final result = await _processOperation(operation);

        if (result == _OpResult.ok) {
          await _deleteOperation(operation.id);
          _operationCompletedController.add(operation);
          processed++;
        } else if (result == _OpResult.rejected) {
          rejected++;
        } else if (isPausedForEntitlement) {
          // Lisans reddi: kalan işlemler de aynı nedenle reddedilir → denemeden
          // dur; hepsi kuyrukta (retry harcamadan) bekler.
          Logger.warning(
              'Sync paused (entitlement ${_entitlementPause!.name}): '
              '${operations.length - i} operation(s) kept in queue');
          return SyncResult(
            success: false,
            message: tOr('mobile.connectivity.paused_because_of_the_license', 'Paused because of the license'),
            processed: processed,
            failed: failed,
            rejected: rejected,
            pausedForEntitlement: true,
          );
        } else {
          failed++;
          if (operation.chain case final chain?) blocked.add(chain);
        }
      }

      Logger.info('Sync completed: $processed processed, $failed failed, '
          '$rejected rejected');

      return SyncResult(
        success: failed == 0 && rejected == 0,
        message: failed == 0
            ? tOr('mobile.connectivity.sync_completed', 'Sync completed')
            : tOr('mobile.connectivity.n_operations_failed',
                '{{n}} operations failed',
                params: {'n': failed}),
        processed: processed,
        failed: failed,
        rejected: rejected,
      );
    } catch (e) {
      Logger.error('Sync failed', e);
      return SyncResult(
        success: false,
        message: tOr('mobile.connectivity.sync_error', 'Sync error: {{error}}',
            params: {'error': '$e'}),
        processed: processed,
        failed: failed,
      );
    } finally {
      _isSyncing = false;
      await _refreshPending();
      await _scheduleRetry();
      if (_addedWhileSyncing && !_disposed && !isPausedForEntitlement) {
        unawaited(syncPendingOperations(dueOnly: true));
      }
    }
  }

  Future<_OpResult> _processOperation(PendingOperation operation) async {
    final handler = _handlers[operation.entityType] ??
        ((_defaultAccepts?.call(operation) ?? true) ? _defaultHandler : null);

    if (handler == null) {
      Logger.warning('No handler for entity type: ${operation.entityType}');
      return _OpResult.failed;
    }

    // İşlemi processing olarak işaretle
    operation.status = PendingOperationStatus.processing;
    await _saveOperation(operation);

    try {
      final success = await handler(operation);

      if (success) {
        operation.status = PendingOperationStatus.completed;
        return _OpResult.ok;
      } else {
        throw Exception('Handler returned false');
      }
    } catch (e) {
      // Lisans reddi KALICI: retry harcama, dead-letter'a düşürme. İşlem
      // bekleyen olarak kalır, kuyruk duraklatılır, banner için sinyal yayınlanır.
      final entitlement = EntitlementSignals.report(e);
      if (entitlement != null) {
        Logger.info(
            'Operation ${operation.id} blocked by licence (${entitlement.name}); queue paused');
        await _saveOperation(operation.copyWith(
          lastError: e.toString(),
          status: PendingOperationStatus.pending,
        ));
        _pauseForEntitlement(entitlement);
        return _OpResult.failed;
      }

      // Permanent refusal (locked payroll month, not allowed, a conflict or
      // the server's own validation — the handler says so with
      // [OfflineWriteRejected]): a retry can never succeed → drop it from the
      // queue and tell the user once.
      final refused = e is OfflineWriteRejected ? e : null;
      final rejection = refused?.reason ??
          (PdksErrors.isPeriodLocked(e)
              ? OperationRejection.periodLocked
              : AccessErrors.isDenied(e)
                  ? OperationRejection.denied
                  // Its text is not lost, so it can be told at once instead of
                  // after three attempts that cannot succeed.
                  : operation.typed != null && isFinalRefusal(e)
                      ? OperationRejection.invalid
                      : null);
      if (rejection != null) {
        Logger.warning('Operation ${operation.id} (${operation.entityType}) '
            'refused by the server (${rejection.name}); removed from queue');
        await _deleteOperation(operation.id);
        // A lock / field-permission refusal gets its own one-line notice
        // (same reason: denied) when the handler did not give one.
        String? noticeKey = refused?.messageKey;
        String? noticeFallback = refused?.fallback;
        if (refused == null && noticeKey == null) {
          switch (AccessErrors.refusalOf(e)) {
            case AccessRefusal.recordLocked:
              noticeKey = RejectedOperation.recordLockedKey;
              noticeFallback = RejectedOperation.recordLockedFallback;
            case AccessRefusal.fieldForbidden:
              noticeKey = RejectedOperation.fieldForbiddenKey;
              noticeFallback = RejectedOperation.fieldForbiddenFallback;
            case AccessRefusal.denied:
            case AccessRefusal.none:
              break;
          }
        }
        final r = RejectedOperation(
          operation,
          rejection,
          messageKey: noticeKey,
          fallback: noticeFallback,
          params: refused?.params ?? const {},
        );
        if (r.typed != null) {
          await _box!.put(operation.id, jsonEncode(r._toJson()));
        }
        _unseenRejections.add(r);
        if (!_operationRejectedController.isClosed) {
          _operationRejectedController.add(r);
        }
        return _OpResult.rejected;
      }

      Logger.error('Operation failed: ${operation.id}', e);

      // Retry sayısını artır; the next automatic attempt waits (back-off).
      // When the server never answered, nothing was judged: a day with a weak
      // connection must not use up the attempts.
      var attempts = operation.retryCount + 1;
      if (isConnectionError(e) && attempts >= _maxRetries) {
        attempts = _maxRetries - 1;
      }
      final updatedOperation = operation.copyWith(
        retryCount: attempts,
        lastError: e.toString(),
        nextAttemptAt: _clock().add(backoffFor(attempts)),
        status: attempts >= _maxRetries
            ? PendingOperationStatus.failed
            : PendingOperationStatus.pending,
      );

      await _saveOperation(updatedOperation);
      _operationFailedController.add(updatedOperation);

      return _OpResult.failed;
    }
  }

  // ============================================
  // BACK-OFF / PENDING COUNT
  // ============================================

  /// Wait after the [attempts]-th failed attempt: base, 2×base, 4×base …
  /// capped at [backoffMax].
  Duration backoffFor(int attempts) {
    final n = attempts < 1 ? 1 : attempts;
    final factor = 1 << (n - 1 > 16 ? 16 : n - 1);
    final wait = backoffBase * factor;
    return wait > backoffMax ? backoffMax : wait;
  }

  Future<void> _refreshPending() async {
    if (!_isInitialized || _box == null || !_box!.isOpen) return;
    try {
      _pendingCount.value = (await getPendingOperations()).length;
    } catch (_) {/* count stays; the next change corrects it */}
  }

  /// A write that was being sent when the app was closed (or crashed) is
  /// still marked "processing" and would never be looked at again: put it
  /// back in the queue. Sending it a second time is safe for the writes that
  /// carry their [PendingOperation.clientRequestId] to the server (inserts that
  /// name their row — [ClientRowId] — work logs, status changes) or are
  /// recognised by their handler; CRM activity and form submissions can still
  /// be stored twice when an answer is lost.
  Future<void> _recoverInterrupted() async {
    try {
      for (final key in _box!.keys.toList()) {
        final json = _box!.get(key);
        if (json == null) continue;
        final op =
            PendingOperation.fromJson(jsonDecode(json) as Map<String, dynamic>);
        if (op.status == PendingOperationStatus.processing) {
          await _saveOperation(
              op.copyWith(status: PendingOperationStatus.pending));
          Logger.info('Interrupted operation ${op.id} put back in the queue');
        }
      }
    } catch (e) {
      Logger.warning('Could not recover interrupted operations', e);
    }
  }

  /// One timer for the earliest waiting write that still has attempts left.
  Future<void> _scheduleRetry() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (_disposed || !_isInitialized || _box == null || !_box!.isOpen) return;
    if (isPausedForEntitlement) return;
    DateTime? earliest;
    try {
      for (final op in await getPendingOperations()) {
        final at = op.nextAttemptAt;
        if (at == null || op.retryCount >= _maxRetries) continue;
        if (earliest == null || at.isBefore(earliest)) earliest = at;
      }
    } catch (_) {
      return;
    }
    if (earliest == null || _disposed) return;
    var wait = earliest.difference(_clock());
    if (wait.isNegative) wait = Duration.zero;
    _retryTimer = Timer(wait + const Duration(milliseconds: 50), () {
      _retryTimer = null;
      if (_isInitialized &&
          _connectivityService.isOnline &&
          !_isSyncing &&
          !isPausedForEntitlement) {
        syncPendingOperations(dueOnly: true);
      }
    });
  }

  // ============================================
  // ENTITLEMENT PAUSE
  // ============================================

  void _pauseForEntitlement(LicenseAccessState state) {
    if (_entitlementPause == state) return;
    _entitlementPause = state;
    if (!_entitlementPauseController.isClosed) {
      _entitlementPauseController.add(state);
    }
  }

  /// Lisans erişimi tekrar `full` olunca çağrılır (`EntitlementService`): duraklatmayı
  /// kaldırır ve çevrimiçiyse bekleyen işlemleri senkronize eder.
  void resumeAfterEntitlement() {
    if (_entitlementPause == null) return;
    _entitlementPause = null;
    if (!_entitlementPauseController.isClosed) {
      _entitlementPauseController.add(null);
    }
    Logger.info('Entitlement restored, resuming offline queue');
    if (_isInitialized && _connectivityService.isOnline && !_isSyncing) {
      syncPendingOperations();
    }
  }

  // ============================================
  // HELPERS
  // ============================================

  void _ensureInitialized() {
    if (!_isInitialized) {
      throw StateError('OfflineSyncService henüz başlatılmadı');
    }
  }

  /// Removal after the write was sent / refused (its owner was checked
  /// before it was sent).
  Future<void> _deleteOperation(String operationId) async {
    await _box!.delete(operationId);
    await _refreshPending();
  }

  Future<void> _saveOperation(PendingOperation operation) async {
    final json = jsonEncode(operation.toJson());
    await _box!.put(operation.id, json);
  }

  String _generateId() => const Uuid().v4();

  // ============================================
  // CLEANUP
  // ============================================

  /// Servisi durdur
  Future<void> dispose() async {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _connectivitySubscription?.cancel();
    _syncProgressController.close();
    _operationAddedController.close();
    _operationCompletedController.close();
    _operationFailedController.close();
    _operationRejectedController.close();
    _entitlementPauseController.close();
    await _box?.close();
    _isInitialized = false;
    Logger.debug('OfflineSyncService disposed');
  }
}

/// Senkronizasyon ilerleme bilgisi
class SyncProgress {
  final int current;
  final int total;
  final PendingOperation currentOperation;

  SyncProgress({
    required this.current,
    required this.total,
    required this.currentOperation,
  });

  double get percentage => total > 0 ? current / total : 0;

  @override
  String toString() => 'SyncProgress($current/$total)';
}

/// Senkronizasyon sonucu
class SyncResult {
  final bool success;
  final String message;
  final int processed;
  final int failed;

  /// Writes the server refused for good and that were removed from the queue.
  final int rejected;

  /// Kuyruk lisans reddi (salt-okunur / kilitli) nedeniyle duraklatıldı mı?
  final bool pausedForEntitlement;

  SyncResult({
    required this.success,
    required this.message,
    required this.processed,
    required this.failed,
    this.rejected = 0,
    this.pausedForEntitlement = false,
  });

  @override
  String toString() =>
      'SyncResult(success: $success, processed: $processed, failed: $failed)';
}
