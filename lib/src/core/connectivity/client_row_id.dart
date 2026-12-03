import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/logger.dart';
import 'offline_sync_service.dart';

/// "The client names the row": a queued insert is sent with a client-made
/// uuid as the row's primary key ([PendingOperation.clientRequestId]), on
/// every attempt. When an attempt reached the server but its answer was lost,
/// the next one hits the primary key (`23505`) — that means "already stored",
/// not an error.
///
/// Works for a table only when ALL of these hold (checked per table in the
/// database, 2026-12-03):
///  * `id` is the primary key with a `gen_random_uuid()` default (no generated
///    or identity column);
///  * `authenticated` may insert `id` (no column-level INSERT grant list);
///  * no BEFORE INSERT trigger overwrites `NEW.id`.
/// Tables where it does not apply stay as they were (see
/// [SupabaseReplayDispatcher.defaultClientIdTables]).
///
/// A `23505` on any OTHER constraint (or `client_request_id_conflict` from a
/// function) means the server holds a different, conflicting row: a retry can
/// never succeed, so it is refused for good ([OfflineWriteRejected]) and the
/// person is told once, instead of three attempts and "gave up".
class ClientRowId {
  ClientRowId._();

  /// Postgres `unique_violation`.
  static const String uniqueViolation = '23505';

  /// Notice for a conflicting row (keyword proposal 20261113190987).
  static const String duplicateKey = 'offline.rejected.duplicate';
  static const String duplicateFallback =
      'An entry saved while offline was not sent: the server already has a conflicting entry.';

  /// `attendance_records`: (staff, day, entry time) is unique and the client
  /// fixes all three, so a hit on it is the same punch stored before.
  static const Set<String> punchSameRow = {
    'attendance_records_staff_id_work_date_entry_time_key',
  };

  /// [row] with `id` set to the write's request id (none when the write has no
  /// uuid key, or the caller already chose an id).
  static Map<String, dynamic> withId(
      Map<String, dynamic> row, PendingOperation op) {
    final id = op.clientRequestId;
    if (id == null || row.containsKey('id')) return row;
    return {...row, 'id': id};
  }

  /// `23505` on the primary key (constraint names end in `_pkey`).
  static bool isPrimaryKeyViolation(Object e) =>
      e is PostgrestException &&
      e.code == uniqueViolation &&
      (e.message.contains('_pkey') ||
          '${e.details}'.contains('Key (id)='));

  /// The refusal to throw for a conflict error, else null. [sameRowConstraints]
  /// = unique constraints whose columns the client itself fixes, so a hit means
  /// the identical row is already there (the punch: staff + day + entry time).
  static OfflineWriteRejected? rejectionFor(Object e,
      {Set<String> sameRowConstraints = const {}}) {
    if (e is! PostgrestException || e.code != uniqueViolation) return null;
    final text = '${e.message} ${e.details}';
    if (sameRowConstraints.any(text.contains)) return null;
    return OfflineWriteRejected(
      OperationRejection.conflict,
      messageKey: duplicateKey,
      fallback: duplicateFallback,
      detail: '${e.code} ${e.message}',
    );
  }

  /// Runs [insert]. Returns `true` when the row was stored now, `false` when it
  /// had been stored before (primary key hit, or one of [sameRowConstraints]).
  /// Throws [OfflineWriteRejected] for any other `23505`; every other error is
  /// rethrown unchanged (retry / back-off as before).
  static Future<bool> insertOnce(
    Future<void> Function() insert, {
    String? what,
    Set<String> sameRowConstraints = const {},
  }) async {
    try {
      await insert();
      return true;
    } on PostgrestException catch (e) {
      if (isPrimaryKeyViolation(e) ||
          (e.code == uniqueViolation &&
              sameRowConstraints
                  .any('${e.message} ${e.details}'.contains))) {
        Logger.info('${what ?? 'row'} is already stored; counted as done');
        return false;
      }
      final refused = rejectionFor(e);
      if (refused != null) {
        Logger.warning('${what ?? 'row'} conflicts with a stored one: ${e.message}');
        throw refused;
      }
      rethrow;
    }
  }
}
