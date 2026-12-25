import 'dart:typed_data';

import 'package:intl/intl.dart';

import '../connectivity/held_writes.dart';
import '../connectivity/offline_sync_service.dart';
import '../di/service_locator.dart';
import '../entity/entity_data_service.dart';
import '../errors/access_errors.dart';
import '../errors/entitlement_errors.dart';
import '../localization/translate_or.dart';
import '../time/app_clock.dart';
import 'fixflow_services.dart';
import 'fixflow_ticket_service.dart';
import 'fixflow_work_order_models.dart';
import 'fixflow_work_order_service.dart';

/// Queue operation types of what a technician writes about a job.
const String kFixflowWorklogOpType = 'fixflow.worklog';
const String kFixflowLineOpType = 'fixflow.wo_line';
const String kFixflowPhotoOpType = 'fixflow.photo';
const String kFixflowFormOpType = 'fixflow.form';

/// What was used, in the words of the person: `45 min`, `2 Piece` (units as the
/// web's line grid names them).
String fixflowAmount({int? minutes, num quantity = 0, String unitCode = ''}) =>
    minutes != null
        ? '$minutes ${tOr('fixflow.mobile.unit_minute_short', 'min')}'
        : '${NumberFormat('#,##0.####').format(quantity)} '
            '${tOr('catalog.unit.$unitCode', unitCode)}';

/// What a technician writes about a job (a ticket or a maintenance): labour,
/// parts, photos, the checklist. Each is stored now or, without a connection, kept on the
/// phone and stored later, once and in the order it was written; status changes
/// ([FixflowStatusService.requestTransition]) and notes stand in the same chain
/// (`recordChain`).
///
/// Labour carries the day of the work and the time it was entered, whenever it
/// reaches the server.
///
/// Every method gives `true` when the entry was kept on the phone, `false` when
/// it is stored, and throws what the server answered when it refused.
class FixflowJobWrites {
  FixflowJobWrites({
    FixflowTicketService? tickets,
    FixflowWorkOrderService? workOrders,
    OfflineSyncService? queue,
    bool Function()? isOffline,
  })  : _tickets = tickets,
        _workOrders = workOrders,
        _held = HeldWrites(queue: queue, isOffline: isOffline);

  final FixflowTicketService? _tickets;
  final FixflowWorkOrderService? _workOrders;
  final HeldWrites _held;

  FixflowTicketService get _files => _tickets ?? FixflowServices.tickets;
  FixflowWorkOrderService get _sheets =>
      _workOrders ?? FixflowServices.workOrders;

  /// Can an entry wait here? (There is no queue before the app is set up.)
  bool get canHold => _held.queue != null;

  /// What waits to be sent about this job, oldest first.
  Future<List<PendingOperation>> waiting(String entityType, String id) async =>
      await _held.queue?.pendingInChain(recordChain(entityType, id)) ??
      const [];

  /// Labour: [minutes] of work on [day] (a calendar day; left out = today in
  /// the zone of the workspace).
  Future<bool> logWork({
    required String entityType,
    required String id,
    required int minutes,
    DateTime? day,
    String? description,
    String? code,
  }) {
    if (minutes <= 0) throw ArgumentError.value(minutes, 'minutes');
    final d = day ?? AppClock.todayDate();
    final text = description?.trim() ?? '';
    return _hold(
      kFixflowWorklogOpType,
      entityType,
      id,
      code,
      {
        'minutes': minutes,
        'day': DateTime.utc(d.year, d.month, d.day)
            .toIso8601String()
            .substring(0, 10),
        if (text.isNotEmpty) 'description': text,
      },
      typed: [
        fixflowAmount(minutes: minutes),
        if (text.isNotEmpty) text,
      ].join('\n'),
    );
  }

  /// A part, a service or labour on the sheet of the job. [workOrderId] = the
  /// sheet, when it is known; otherwise it is looked up, and opened if there
  /// is none, when the line is stored.
  Future<bool> addLine({
    required String entityType,
    required String id,
    required FixflowWorkOrderLineInput line,
    String? workOrderId,
    String? code,
  }) =>
      _hold(
        kFixflowLineOpType,
        entityType,
        id,
        code,
        {
          if (workOrderId != null) 'workOrderId': workOrderId,
          'line': line.toRow(),
        },
        typed: [
          line.description,
          fixflowAmount(
              minutes: line.workedMinutes,
              quantity: line.quantity,
              unitCode: line.unitCode),
        ].join('\n'),
      );

  /// A photo or another file.
  Future<bool> addPhoto({
    required String entityType,
    required String id,
    required Uint8List bytes,
    required String fileName,
    String? mimeType,
    String? code,
  }) =>
      _hold(
        kFixflowPhotoOpType,
        entityType,
        id,
        code,
        {
          'fileName': fileName,
          if (mimeType != null) 'mimeType': mimeType,
        },
        file: bytes,
      );

  /// The filled in checklist (the form that is bound to the job). [typed]: the
  /// answers in words, kept in case the server refuses them.
  ///
  /// Somebody else has filled it in meanwhile: refused
  /// ([OfflineWriteRejected]), so that theirs stays the one that counts.
  Future<bool> fillForm({
    required String entityType,
    required String id,
    required String templateId,
    required Map<String, dynamic> values,
    String? typed,
    String? code,
  }) =>
      _hold(kFixflowFormOpType, entityType, id, code,
          {'templateId': templateId, 'values': values},
          typed: typed);

  Future<bool> _hold(String kind, String entityType, String id, String? code,
          Map<String, dynamic> data,
          {String? typed, Uint8List? file}) =>
      _held.sendOrHold(
        kind: kind,
        chain: recordChain(entityType, id),
        entityId: id,
        data: {'entityType': entityType, 'entityId': id, ...data},
        send: _send,
        typed: typed,
        label: code,
        file: file,
      );

  /// Stores one entry; the row gets the id of the entry, so that a second
  /// attempt after a lost answer finds it there.
  Future<bool> _send(PendingOperation op) async {
    final d = op.data;
    final entityType = '${d['entityType']}';
    final id = '${d['entityId']}';
    switch (op.entityType) {
      case kFixflowWorklogOpType:
        await _files.addWorklog(
          entityType: entityType,
          entityId: id,
          minutes: (d['minutes'] as num).toInt(),
          description: d['description'] as String?,
          workDate: DateTime.parse('${d['day']}'),
          at: op.createdAt,
          id: op.clientRequestId,
        );
      case kFixflowLineOpType:
        await _sheets.addLine(
          d['workOrderId'] as String? ?? await _sheets.sheetIdOf(id, entityType),
          FixflowWorkOrderLineInput.fromRow(
              Map<String, dynamic>.from(d['line'] as Map),
              id: op.clientRequestId),
        );
      case kFixflowPhotoOpType:
        final bytes = await HeldWrites.fileOf(op);
        if (bytes == null) {
          throw OfflineWriteRejected(
            OperationRejection.invalid,
            messageKey: 'fixflow.mobile.photo_gone',
            fallback:
                'A photo for {{code}} was not sent: it is no longer on this phone.',
            params: _named(op),
            detail: 'file missing',
          );
        }
        await _files.uploadAttachment(
          entityType: entityType,
          entityId: id,
          bytes: bytes,
          fileName: '${d['fileName']}',
          mimeType: d['mimeType'] as String?,
          at: op.createdAt,
          id: op.clientRequestId,
        );
        await HeldWrites.dropFile(op);
      case kFixflowFormOpType:
        await _refuseSecondForm(op);
        await sl<EntityDataService>().submitEntity(
          templateId: '${d['templateId']}',
          values: Map<String, dynamic>.from(d['values'] as Map),
          entityType: entityType,
          entityId: id,
          clientRequestId: op.clientRequestId,
        );
      default:
        return false;
    }
    return true;
  }

  static Future<void> _refuseSecondForm(PendingOperation op) async {
    final there = await sl<EntityDataService>()
        .formAnswerOf('${op.data['entityType']}', '${op.data['entityId']}');
    // The same request again (its answer was lost on the way) is no second one.
    if (there == null || there.requestId == op.clientRequestId) return;
    throw OfflineWriteRejected(
      OperationRejection.conflict,
      messageKey: 'fixflow.mobile.checklist_taken',
      fallback:
          'Somebody else has filled in the checklist of {{code}} meanwhile. Theirs was kept, nothing was overwritten.',
      params: _named(op),
      detail: 'a form answer exists',
    );
  }

  /// Replay handler of these types: like [_send], but what the server refuses
  /// for good is told to the person and not tried again.
  Future<bool> replay(PendingOperation op) async {
    try {
      if (op.entityType == kFixflowFormOpType) {
        await _refuseSecondForm(op);
        // It knows which answers of the form function are final.
        return await sl<EntityDataService>().replaySubmit(op);
      }
      return await _send(op);
    } catch (e) {
      if (e is OfflineWriteRejected ||
          isEntitlementError(e) != null ||
          !isFinalRefusal(e)) {
        rethrow;
      }
      final denied = AccessErrors.isDenied(e);
      throw OfflineWriteRejected(
        denied ? OperationRejection.denied : OperationRejection.invalid,
        messageKey: denied
            ? 'fixflow.mobile.entry_denied'
            : 'fixflow.mobile.entry_invalid',
        fallback: denied
            ? 'An entry for {{code}} was not saved: the sheet is locked, or the job is not yours any more.'
            : 'An entry for {{code}} was not saved: the server did not accept it.',
        params: _named(op),
        detail: '$e',
      );
    }
  }

  static Map<String, Object?> _named(PendingOperation op) =>
      {'code': '${op.data['label'] ?? ''}'};
}
