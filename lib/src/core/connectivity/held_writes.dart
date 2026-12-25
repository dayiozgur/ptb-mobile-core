import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../di/service_locator.dart';
import '../errors/access_errors.dart';
import '../storage/held_files.dart';
import '../utils/logger.dart';
import 'connection_error.dart';
import 'connectivity_service.dart';
import 'offline_sync_service.dart';

/// Was this the server's last word on a write (not allowed, a wrong or missing
/// value, the record is gone)? Trying again cannot help. A lost connection, a
/// timeout, a full server or an expired session are not.
bool isFinalRefusal(Object e) => switch (e) {
      OfflineWriteRejected() => true,
      _ when isConnectionError(e) => false,
      _ when AccessErrors.isDenied(e) => true,
      // Class 22 = a wrong value, 23 = a broken rule of the table, 55000 = not
      // in this state (locked), P0001 = a rule of the server's own.
      PostgrestException(:final code?) =>
        RegExp(r'^(22|23|55000$|P0001$)').hasMatch(code),
      StorageException(:final statusCode) =>
        const {'400', '404', '413', '415', '422'}.contains(statusCode),
      _ => false,
    };

/// The chain of everything that is written about one record, whichever part of
/// the app writes it.
String recordChain(String entityType, String id) => 'record:$entityType:$id';

/// A write of a person at work: done now, or — without a connection — kept on
/// the phone and done later, once and in its order.
///
/// The same function sends it both times (it is the replay handler of its
/// type), and it carries the same id both times
/// ([PendingOperation.clientRequestId]): when the server stored it but the
/// answer was lost on the way, the second attempt finds it there.
class HeldWrites {
  HeldWrites({OfflineSyncService? queue, bool Function()? isOffline})
      : _queue = queue,
        _isOffline = isOffline;

  final OfflineSyncService? _queue;
  final bool Function()? _isOffline;

  OfflineSyncService? get queue {
    final q = _queue ??
        (sl.isRegistered<OfflineSyncService>()
            ? sl<OfflineSyncService>()
            : null);
    return q != null && q.isInitialized ? q : null;
  }

  bool get isOffline =>
      _isOffline?.call() ??
      (sl.isRegistered<ConnectivityService>() &&
          sl<ConnectivityService>().isOffline);

  /// `true` = kept on the phone, `false` = done now. Throws what the server
  /// answered when it refused; nothing is kept then.
  ///
  /// It is kept when there is no connection, when the connection is lost while
  /// it is sent, and when an earlier write of its [chain] still waits: an
  /// entry never overtakes the one before it.
  ///
  /// [typed]: see [PendingOperation.typed]. [label] names the record in the
  /// list of what waits. [file] is kept beside the write; the sender reads it
  /// with [fileOf].
  Future<bool> sendOrHold({
    required String kind,
    required String chain,
    required String entityId,
    required Map<String, dynamic> data,
    required OperationHandler send,
    PendingOperationType type = PendingOperationType.create,
    String? typed,
    String? label,
    Uint8List? file,
  }) async {
    final id = const Uuid().v4();
    final payload = {
      ...data,
      if (label != null) 'label': label,
      if (file != null) _bytes: file.length,
    };
    final q = queue;
    final waits =
        q != null && (isOffline || (await q.pendingInChain(chain)).isNotEmpty);
    if (!waits) {
      if (file != null) _sending[id] = file;
      try {
        final done = await send(PendingOperation(
          id: id,
          type: type,
          entityType: kind,
          entityId: entityId,
          data: payload,
          createdAt: DateTime.now(),
          idempotencyKey: id,
        ));
        if (done) return false;
        throw StateError('$kind was not stored');
      } catch (e) {
        if (q == null || !isConnectionError(e)) rethrow;
        Logger.info('$kind: the connection was lost; kept on the phone');
      } finally {
        _sending.remove(id);
      }
    }
    Future<void> enqueue() => q.addOperation(
          type: type,
          entityType: kind,
          entityId: entityId,
          data: payload,
          idempotencyKey: id,
          chain: chain,
          typed: typed,
        );
    await (file == null ? enqueue() : _withFile(q, id, file, enqueue));
    return true;
  }

  // ─── Files ──────────────────────────────────────────────────────────────

  static const String _bytes = 'bytes';

  /// Files of writes that are being sent directly.
  static final Map<String, Uint8List> _sending = {};

  /// The file of a write (null: it is no longer on this phone).
  static Future<Uint8List?> fileOf(PendingOperation op) async =>
      _sending[op.idempotencyKey] ?? await HeldFiles.read(op.idempotencyKey!);

  /// The write is done: its file is not needed any more.
  static Future<void> dropFile(PendingOperation op) async {
    if (_sending.containsKey(op.idempotencyKey)) return;
    await HeldFiles.delete(op.idempotencyKey!);
  }

  /// One after the other: the clean-up of one must not meet the file of
  /// another whose write is just being put into the queue.
  static Future<void> _turn = Future.value();

  static Future<void> _withFile(OfflineSyncService q, String id, Uint8List file,
      Future<void> Function() enqueue) {
    final turn = _turn.then((_) async {
      final stored = await q.storedOperations();
      var used = file.length;
      for (final op in stored) {
        used += (op.data[_bytes] as num?)?.toInt() ?? 0;
      }
      if (used > HeldFiles.maxBytes) throw const HeldFilesFull();
      await HeldFiles.keepOnly(
          {for (final op in stored) op.idempotencyKey ?? op.id});
      await HeldFiles.put(id, file);
      await enqueue();
    });
    _turn = turn.catchError((_) {});
    return turn;
  }
}

/// No room for another file on the phone: those that wait must be sent first.
class HeldFilesFull implements Exception {
  const HeldFilesFull();

  @override
  String toString() => 'HeldFilesFull(${HeldFiles.maxBytes} bytes)';
}
