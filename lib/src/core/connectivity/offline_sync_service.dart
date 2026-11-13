import 'dart:async';
import 'dart:convert';

import 'package:hive_flutter/hive_flutter.dart';

import '../di/service_locator.dart';
import '../errors/access_errors.dart';
import '../errors/entitlement_errors.dart';
import '../hr/pdks_errors.dart';
import '../localization/localization_service.dart';
import '../storage/hive_encryption.dart';
import '../utils/logger.dart';
import 'connectivity_service.dart';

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
  failed('FAILED');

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
        'status': status.value,
      };

  // --- Generic-write payload okuyucuları (tipe göre güvenli) ---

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
    PendingOperationStatus? status,
  }) {
    return PendingOperation(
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
}

/// A queued write the server refused permanently. It has been REMOVED from
/// the queue (retrying can never succeed); the UI tells the user once.
class RejectedOperation {
  final PendingOperation operation;
  final OperationRejection reason;
  const RejectedOperation(this.operation, this.reason);

  /// Keyword keys of the one-line notice.
  static const String periodLockedKey = 'offline.rejected.period_locked';
  static const String deniedKey = 'offline.rejected.denied';

  /// Translated notice for the user (built-in tr / en / de fallbacks).
  String get message {
    final key =
        reason == OperationRejection.periodLocked ? periodLockedKey : deniedKey;
    final fallback = reason == OperationRejection.periodLocked
        ? 'An entry saved while offline was not sent: the month is locked for payroll.'
        : 'An entry saved while offline was refused by the server (no permission) and discarded.';
    if (!sl.isRegistered<LocalizationService>()) return fallback;
    final v = sl<LocalizationService>().translate(key);
    return v == key ? fallback : v;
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
  StreamSubscription? _connectivitySubscription;

  // Handler'lar (entity type -> handler)
  final Map<String, OperationHandler> _handlers = {};

  // entityType için özel handler bulunamazsa devreye giren yedek handler.
  // FORM-SUBMIT DIŞI generic write akışları (genericRpc/tableInsert) için tek
  // bir dispatcher'ı (ör. SupabaseReplayDispatcher.dispatch) buraya bağlamak
  // yeterlidir; her fonksiyon/tablo için ayrı handler kaydına gerek kalmaz.
  OperationHandler? _defaultHandler;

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

  OfflineSyncService({
    required ConnectivityService connectivityService,
  }) : _connectivityService = connectivityService;

  // ============================================
  // GETTERS
  // ============================================

  /// Başlatıldı mı?
  bool get isInitialized => _isInitialized;

  /// Senkronizasyon devam ediyor mu?
  bool get isSyncing => _isSyncing;

  /// Bekleyen işlem sayısı
  Future<int> get pendingCount async {
    final operations = await getPendingOperations();
    return operations.length;
  }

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

  /// Rejections that no screen has shown yet; clears the list.
  List<RejectedOperation> takeUnseenRejections() {
    final list = List<RejectedOperation>.of(_unseenRejections);
    _unseenRejections.clear();
    return list;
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

      // Online ise bekleyen işlemleri senkronize et
      if (_connectivityService.isOnline) {
        syncPendingOperations();
      }

      _isInitialized = true;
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
  void registerDefaultHandler(OperationHandler handler) {
    _defaultHandler = handler;
    Logger.debug('Default (fallback) handler registered');
  }

  /// Yedek handler'ı kaldır.
  void unregisterDefaultHandler() {
    _defaultHandler = null;
    Logger.debug('Default (fallback) handler unregistered');
  }

  // ============================================
  // OPERATIONS MANAGEMENT
  // ============================================

  /// Bekleyen işlem ekle
  Future<PendingOperation> addOperation({
    required PendingOperationType type,
    required String entityType,
    String? entityId,
    required Map<String, dynamic> data,
    String? idempotencyKey,
  }) async {
    _ensureInitialized();

    final operation = PendingOperation(
      id: _generateId(),
      type: type,
      entityType: entityType,
      entityId: entityId,
      data: data,
      createdAt: DateTime.now(),
      idempotencyKey: idempotencyKey,
    );

    await _saveOperation(operation);
    _operationAddedController.add(operation);

    Logger.debug(
        'Operation added: ${operation.type.value} ${operation.entityType}');

    // Online ise hemen senkronize et (lisans-duraklatmada bekler).
    if (_connectivityService.isOnline &&
        !_isSyncing &&
        !isPausedForEntitlement) {
      syncPendingOperations();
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

  /// Bekleyen işlemleri getir
  Future<List<PendingOperation>> getPendingOperations() async {
    _ensureInitialized();

    final operations = <PendingOperation>[];
    for (final key in _box!.keys) {
      final json = _box!.get(key);
      if (json != null) {
        try {
          final data = jsonDecode(json) as Map<String, dynamic>;
          final operation = PendingOperation.fromJson(data);
          if (operation.status == PendingOperationStatus.pending ||
              operation.status == PendingOperationStatus.failed) {
            operations.add(operation);
          }
        } catch (e) {
          Logger.warning('Failed to parse operation: $key', e);
        }
      }
    }

    // Oluşturulma tarihine göre sırala
    operations.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return operations;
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

  /// İşlem sil
  Future<void> removeOperation(String operationId) async {
    _ensureInitialized();
    await _box!.delete(operationId);
    Logger.debug('Operation removed: $operationId');
  }

  /// Tüm bekleyen işlemleri temizle
  Future<void> clearAllOperations() async {
    _ensureInitialized();
    await _box!.clear();
    Logger.info('All pending operations cleared');
  }

  // ============================================
  // SYNCHRONIZATION
  // ============================================

  /// Bekleyen işlemleri senkronize et
  Future<SyncResult> syncPendingOperations() async {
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
        message: 'Lisans nedeniyle duraklatıldı',
        processed: 0,
        failed: 0,
        pausedForEntitlement: true,
      );
    }

    _isSyncing = true;
    int processed = 0;
    int failed = 0;
    int rejected = 0;

    try {
      // Dead-letter: retry sınırını aşan işlemleri döngü dışında tut. Böylece
      // kalıcı başarısız bir işlem her senkronizasyonda sonsuza dek yeniden
      // denenmez; kuyrukta kalır (getDeadLetteredOperations ile incelenebilir).
      final operations = (await getPendingOperations())
          .where((op) => op.retryCount < _maxRetries)
          .toList();

      if (operations.isEmpty) {
        return SyncResult(
          success: true,
          message: 'Bekleyen işlem yok',
          processed: 0,
          failed: 0,
        );
      }

      Logger.info('Syncing ${operations.length} pending operations...');

      for (int i = 0; i < operations.length; i++) {
        final operation = operations[i];

        // İlerleme bildir
        _syncProgressController.add(SyncProgress(
          current: i + 1,
          total: operations.length,
          currentOperation: operation,
        ));

        final result = await _processOperation(operation);

        if (result == _OpResult.ok) {
          await removeOperation(operation.id);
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
            message: 'Lisans nedeniyle duraklatıldı',
            processed: processed,
            failed: failed,
            rejected: rejected,
            pausedForEntitlement: true,
          );
        } else {
          failed++;
        }
      }

      Logger.info('Sync completed: $processed processed, $failed failed, '
          '$rejected rejected');

      return SyncResult(
        success: failed == 0 && rejected == 0,
        message: failed == 0
            ? 'Senkronizasyon tamamlandı'
            : '$failed işlem başarısız oldu',
        processed: processed,
        failed: failed,
        rejected: rejected,
      );
    } catch (e) {
      Logger.error('Sync failed', e);
      return SyncResult(
        success: false,
        message: 'Senkronizasyon hatası: $e',
        processed: processed,
        failed: failed,
      );
    } finally {
      _isSyncing = false;
    }
  }

  Future<_OpResult> _processOperation(PendingOperation operation) async {
    final handler = _handlers[operation.entityType] ?? _defaultHandler;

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

      // Permanent refusal (locked payroll month, not allowed): a retry can
      // never succeed → drop it from the queue and tell the user once.
      final rejection = PdksErrors.isPeriodLocked(e)
          ? OperationRejection.periodLocked
          : AccessErrors.isDenied(e)
              ? OperationRejection.denied
              : null;
      if (rejection != null) {
        Logger.warning('Operation ${operation.id} (${operation.entityType}) '
            'refused by the server (${rejection.name}); removed from queue');
        await removeOperation(operation.id);
        final r = RejectedOperation(operation, rejection);
        _unseenRejections.add(r);
        if (!_operationRejectedController.isClosed) {
          _operationRejectedController.add(r);
        }
        return _OpResult.rejected;
      }

      Logger.error('Operation failed: ${operation.id}', e);

      // Retry sayısını artır
      final updatedOperation = operation.copyWith(
        retryCount: operation.retryCount + 1,
        lastError: e.toString(),
        status: operation.retryCount + 1 >= _maxRetries
            ? PendingOperationStatus.failed
            : PendingOperationStatus.pending,
      );

      await _saveOperation(updatedOperation);
      _operationFailedController.add(updatedOperation);

      return _OpResult.failed;
    }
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

  Future<void> _saveOperation(PendingOperation operation) async {
    final json = jsonEncode(operation.toJson());
    await _box!.put(operation.id, json);
  }

  String _generateId() {
    return '${DateTime.now().millisecondsSinceEpoch}_${_box!.length}';
  }

  // ============================================
  // CLEANUP
  // ============================================

  /// Servisi durdur
  Future<void> dispose() async {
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
