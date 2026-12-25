/// FixFlow work-order sheet + lines (parts / labour / services) — mobile
/// mirror of the web `fixflow-core` work-order models
/// (`work-order.models.ts`, migration `20261214400002_fixflow_work_orders`).
///
/// Every money total is computed by the DATABASE (generated columns + the
/// `fixflow_work_order_totals` view); the device only reads them. The only
/// client-side arithmetic is the labour quantity (minutes / 60, the same
/// rounding the web uses and the database trigger re-applies).
library;

/// `fixflow_work_orders.status`.
class FixflowWorkOrderStatus {
  FixflowWorkOrderStatus._();

  static const String open = 'open';
  static const String readyToInvoice = 'ready_to_invoice';
  static const String invoiced = 'invoiced';
  static const String notBillable = 'not_billable';

  static const List<String> all = [open, readyToInvoice, invoiced, notBillable];
}

/// `fixflow_work_order_lines.line_type`.
class FixflowLineType {
  FixflowLineType._();

  static const String part = 'part';
  static const String labour = 'labour';
  static const String service = 'service';
  static const String other = 'other';

  static const List<String> all = [part, labour, service, other];

  /// Types a person can add from the phone, in picker order.
  static const List<String> addable = [part, labour, service, other];
}

double? _num(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String && v.trim().isNotEmpty) return double.tryParse(v);
  return null;
}

String? _str(Object? v) {
  if (v is String && v.isNotEmpty) return v;
  return null;
}

/// One sheet per ticket or maintenance (`fixflow_work_orders`).
class FixflowWorkOrder {
  final String id;
  final String? ticketId;
  final String? maintenanceId;
  final String currency;
  final String status;
  final String? priceListId;

  const FixflowWorkOrder({
    required this.id,
    required this.currency,
    required this.status,
    this.ticketId,
    this.maintenanceId,
    this.priceListId,
  });

  /// Lines can change only while the sheet is `open`; ready / invoiced /
  /// not-billable sheets are locked by the row rule (web `isOpen`).
  bool get isOpen => status == FixflowWorkOrderStatus.open;

  /// Null when the row does not have the shape the sheet needs.
  static FixflowWorkOrder? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = _str(raw['id']);
    final currency = _str(raw['currency']);
    final status = raw['status'];
    if (id == null || currency == null) return null;
    if (status is! String || !FixflowWorkOrderStatus.all.contains(status)) {
      return null;
    }
    return FixflowWorkOrder(
      id: id,
      ticketId: _str(raw['ticket_id']),
      maintenanceId: _str(raw['maintenance_id']),
      currency: currency,
      status: status,
      priceListId: _str(raw['price_list_id']),
    );
  }
}

/// A stored line (`fixflow_work_order_lines`). Totals are generated columns.
class FixflowWorkOrderLine {
  final String id;
  final String workOrderId;
  final String lineType;
  final String? itemId;
  final String description;
  final String unitCode;
  final String unitUnece;
  final double quantity;
  final double unitPrice;
  final double discountPct;
  final double taxRatePercent;
  final bool billable;
  final int? workedMinutes;
  final String? technicianStaffId;

  /// Day of the work (`yyyy-MM-dd`), when it is known.
  final String? performedOn;
  final String? createdBy;
  final int sortOrder;
  final double lineNet;
  final double taxAmount;
  final double lineTotal;

  const FixflowWorkOrderLine({
    required this.id,
    required this.workOrderId,
    required this.lineType,
    required this.description,
    required this.quantity,
    required this.unitPrice,
    this.itemId,
    this.unitCode = 'piece',
    this.unitUnece = 'C62',
    this.discountPct = 0,
    this.taxRatePercent = 0,
    this.billable = true,
    this.workedMinutes,
    this.technicianStaffId,
    this.performedOn,
    this.createdBy,
    this.sortOrder = 0,
    this.lineNet = 0,
    this.taxAmount = 0,
    this.lineTotal = 0,
  });

  bool get isLabour => lineType == FixflowLineType.labour;

  /// A labour line with worked minutes: the database derives the quantity
  /// (hours) from the minutes on every write, so the quantity is not edited.
  bool get quantityIsDerived => isLabour && workedMinutes != null;

  static FixflowWorkOrderLine? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = _str(raw['id']);
    final woId = _str(raw['work_order_id']);
    final type = raw['line_type'];
    final description = _str(raw['description']);
    final qty = _num(raw['quantity']);
    final price = _num(raw['unit_price']);
    if (id == null || woId == null || description == null) return null;
    if (qty == null || price == null) return null;
    if (type is! String || !FixflowLineType.all.contains(type)) return null;
    final minutes = _num(raw['worked_minutes']);
    return FixflowWorkOrderLine(
      id: id,
      workOrderId: woId,
      lineType: type,
      itemId: _str(raw['item_id']),
      description: description,
      unitCode: _str(raw['unit_code']) ?? 'piece',
      unitUnece: _str(raw['unit_unece']) ?? 'C62',
      quantity: qty,
      unitPrice: price,
      discountPct: _num(raw['discount_pct']) ?? 0,
      taxRatePercent: _num(raw['tax_rate_percent']) ?? 0,
      billable: raw['billable'] is bool ? raw['billable'] as bool : true,
      workedMinutes: minutes?.round(),
      technicianStaffId: _str(raw['technician_staff_id']),
      performedOn: _str(raw['performed_on']),
      createdBy: _str(raw['created_by']),
      sortOrder: _num(raw['sort_order'])?.round() ?? 0,
      lineNet: _num(raw['line_net']) ?? 0,
      taxAmount: _num(raw['tax_amount']) ?? 0,
      lineTotal: _num(raw['line_total']) ?? 0,
    );
  }
}

/// `fixflow_work_order_totals` (security_invoker view). Net money, 2 decimals.
class FixflowWorkOrderTotals {
  final String currency;
  final int lineCount;
  final double netTotal;
  final double taxTotal;
  final double grandTotal;
  final double partsNet;
  final double labourNet;
  final int labourMinutes;

  const FixflowWorkOrderTotals({
    required this.currency,
    this.lineCount = 0,
    this.netTotal = 0,
    this.taxTotal = 0,
    this.grandTotal = 0,
    this.partsNet = 0,
    this.labourNet = 0,
    this.labourMinutes = 0,
  });

  static FixflowWorkOrderTotals? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final currency = _str(raw['currency']);
    final grand = _num(raw['grand_total']);
    if (currency == null || grand == null) return null;
    return FixflowWorkOrderTotals(
      currency: currency,
      lineCount: _num(raw['line_count'])?.round() ?? 0,
      netTotal: _num(raw['net_total']) ?? 0,
      taxTotal: _num(raw['tax_total']) ?? 0,
      grandTotal: grand,
      partsNet: _num(raw['parts_net']) ?? 0,
      labourNet: _num(raw['labour_net']) ?? 0,
      labourMinutes: _num(raw['labour_minutes'])?.round() ?? 0,
    );
  }
}

/// `fixflow_work_order_cost_totals`: the view returns NO row without
/// `fixflow.cost.view`, so a non-null value means the caller may see cost.
class FixflowWorkOrderCostTotals {
  final String currency;
  final double costTotal;
  final double margin;
  final int linesWithoutCost;

  const FixflowWorkOrderCostTotals({
    required this.currency,
    required this.costTotal,
    required this.margin,
    this.linesWithoutCost = 0,
  });

  static FixflowWorkOrderCostTotals? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final currency = _str(raw['currency']);
    final cost = _num(raw['cost_total']);
    final margin = _num(raw['margin']);
    if (currency == null || cost == null || margin == null) return null;
    return FixflowWorkOrderCostTotals(
      currency: currency,
      costTotal: cost,
      margin: margin,
      linesWithoutCost: _num(raw['lines_without_cost'])?.round() ?? 0,
    );
  }
}

/// Sheet + lines + totals (+ cost when the caller may see it).
class FixflowWorkOrderSnapshot {
  final FixflowWorkOrder order;
  final List<FixflowWorkOrderLine> lines;
  final FixflowWorkOrderTotals? totals;
  final FixflowWorkOrderCostTotals? cost;

  const FixflowWorkOrderSnapshot({
    required this.order,
    this.lines = const [],
    this.totals,
    this.cost,
  });
}

/// A catalogue item for the picker (`catalog_items`, active only).
class FixflowCatalogItem {
  final String id;
  final String code;
  final String name;
  final String itemType;
  final double listPrice;
  final String currency;

  const FixflowCatalogItem({
    required this.id,
    required this.code,
    required this.name,
    required this.itemType,
    required this.listPrice,
    required this.currency,
  });

  static FixflowCatalogItem? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = _str(raw['id']);
    final name = _str(raw['name']);
    final code = _str(raw['code']) ?? '';
    final currency = _str(raw['currency']);
    final price = _num(raw['list_price']);
    if (id == null || name == null || currency == null || price == null) {
      return null;
    }
    return FixflowCatalogItem(
      id: id,
      code: code,
      name: name,
      itemType: _str(raw['item_type']) ?? 'product',
      listPrice: price,
      currency: currency,
    );
  }

  /// Which line type a picked item becomes (web grid: `part`, labour form:
  /// `labour`; services stay services, everything else is a part).
  String get lineType {
    switch (itemType) {
      case 'labour':
        return FixflowLineType.labour;
      case 'service':
        return FixflowLineType.service;
      default:
        return FixflowLineType.part;
    }
  }
}

/// `fn_catalog_resolve_price` answer. [unitPrice] is null when no price
/// applies (`source == 'no_price'`) — the person then types the price.
class FixflowResolvedPrice {
  final double? unitPrice;
  final String currency;
  final String source;
  final double taxRatePercent;
  final String unitCode;
  final String unitUnece;

  const FixflowResolvedPrice({
    required this.currency,
    required this.source,
    this.unitPrice,
    this.taxRatePercent = 0,
    this.unitCode = 'piece',
    this.unitUnece = 'C62',
  });

  static FixflowResolvedPrice? tryParse(Object? raw) {
    final row = raw is List ? (raw.isEmpty ? null : raw.first) : raw;
    if (row is! Map) return null;
    final currency = _str(row['currency']);
    final source = _str(row['source']);
    if (currency == null || source == null) return null;
    return FixflowResolvedPrice(
      currency: currency,
      source: source,
      unitPrice: _num(row['unit_price']),
      taxRatePercent: _num(row['tax_rate_percent']) ?? 0,
      unitCode: _str(row['unit_code']) ?? 'piece',
      unitUnece: _str(row['unit_unece']) ?? 'C62',
    );
  }
}

/// Writable fields of a new line (the database sets tenant, author, totals).
class FixflowWorkOrderLineInput {
  final String lineType;
  final String? itemId;
  final String description;
  final String unitCode;
  final String unitUnece;
  final double quantity;
  final double unitPrice;
  final double discountPct;
  final double taxRatePercent;
  final int? workedMinutes;
  final int sortOrder;

  /// Day of the work (`yyyy-MM-dd`), not of sending; for labour.
  final String? performedOn;

  /// Whose work a labour line is; left out = the person who writes it.
  final String? technicianStaffId;

  /// Id of the row: a line that is sent again is the same line.
  final String? id;

  const FixflowWorkOrderLineInput({
    required this.lineType,
    required this.description,
    required this.quantity,
    required this.unitPrice,
    this.itemId,
    this.unitCode = 'piece',
    this.unitUnece = 'C62',
    this.discountPct = 0,
    this.taxRatePercent = 0,
    this.workedMinutes,
    this.sortOrder = 0,
    this.performedOn,
    this.technicianStaffId,
    this.id,
  });

  /// The row of the table (see [fromRow]); its sheet, tenant, author and
  /// totals are not part of it.
  Map<String, dynamic> toRow() => {
        if (id != null) 'id': id,
        'line_type': lineType,
        'item_id': itemId,
        'description': description.trim(),
        'unit_code': unitCode,
        'unit_unece': unitUnece,
        'quantity': quantity,
        'unit_price': unitPrice,
        'discount_pct': discountPct,
        'tax_rate_percent': taxRatePercent,
        'billable': true,
        'worked_minutes':
            lineType == FixflowLineType.labour ? workedMinutes : null,
        'sort_order': sortOrder,
        if (performedOn != null) 'performed_on': performedOn,
        if (technicianStaffId != null) 'technician_staff_id': technicianStaffId,
      };

  /// A line that waited on the phone, with the [id] it is stored under.
  factory FixflowWorkOrderLineInput.fromRow(Map<String, dynamic> row,
          {String? id}) =>
      FixflowWorkOrderLineInput(
        id: id,
        lineType: _str(row['line_type']) ?? FixflowLineType.other,
        itemId: _str(row['item_id']),
        description: _str(row['description']) ?? '',
        unitCode: _str(row['unit_code']) ?? 'piece',
        unitUnece: _str(row['unit_unece']) ?? 'C62',
        quantity: _num(row['quantity']) ?? 0,
        unitPrice: _num(row['unit_price']) ?? 0,
        discountPct: _num(row['discount_pct']) ?? 0,
        taxRatePercent: _num(row['tax_rate_percent']) ?? 0,
        workedMinutes: _num(row['worked_minutes'])?.round(),
        sortOrder: _num(row['sort_order'])?.round() ?? 0,
        performedOn: _str(row['performed_on']),
        technicianStaffId: _str(row['technician_staff_id']),
      );

  /// A labour line from worked minutes: quantity = hours, unit hour / HUR
  /// (what the web sends; the database trigger enforces the same).
  factory FixflowWorkOrderLineInput.labour({
    required String description,
    required int minutes,
    required double hourlyRate,
    String? itemId,
    double taxRatePercent = 0,
    int sortOrder = 0,
    String? performedOn,
  }) =>
      FixflowWorkOrderLineInput(
        lineType: FixflowLineType.labour,
        itemId: itemId,
        description: description,
        unitCode: 'hour',
        unitUnece: 'HUR',
        quantity: FixflowWorkOrderRules.hoursOf(minutes),
        unitPrice: hourlyRate,
        taxRatePercent: taxRatePercent,
        workedMinutes: minutes,
        sortOrder: sortOrder,
        performedOn: performedOn,
      );
}

/// Pure rules of the sheet — the same ones the web service + the row rules
/// apply, so the phone refuses before sending what the database would refuse.
class FixflowWorkOrderRules {
  FixflowWorkOrderRules._();

  /// `description` length bound (`fixflow_wo_lines_description_shape`).
  static const int maxDescription = 500;

  /// Minutes → hours, 4 decimals (web `Math.round(m / 60 * 10000) / 10000`).
  static double hoursOf(int minutes) => (minutes / 60 * 10000).round() / 10000;

  /// Add a line: the sheet is open AND the caller manages work orders or is
  /// the ticket's assignee (RLS `fixflow_wo_lines_ins`; the "subordinate
  /// technician" branch is only known to the database, which then decides).
  static bool canAdd({
    required bool sheetOpen,
    required bool canManage,
    required bool isAssignee,
  }) =>
      sheetOpen && (canManage || isAssignee);

  /// Change / remove a line: sheet open AND (manage OR author of the line)
  /// (RLS `fixflow_wo_lines_upd` / `_del`).
  static bool canChange({
    required bool sheetOpen,
    required bool canManage,
    required String? lineCreatedBy,
    required String? userId,
  }) =>
      sheetOpen && (canManage || (userId != null && lineCreatedBy == userId));

  /// First problem of a new / changed line as a stable code, or null.
  /// Codes: `description`, `quantity`, `price`, `discount`, `tax`, `minutes`.
  static String? validate({
    required String description,
    required double quantity,
    required double unitPrice,
    double discountPct = 0,
    double taxRatePercent = 0,
    int? minutes,
    bool labour = false,
  }) {
    final d = description.trim();
    if (d.isEmpty || d.length > maxDescription) return 'description';
    if (labour) {
      if (minutes == null || minutes <= 0) return 'minutes';
    } else if (!(quantity > 0)) {
      return 'quantity';
    }
    if (unitPrice < 0 || unitPrice.isNaN) return 'price';
    if (discountPct < 0 || discountPct > 100) return 'discount';
    if (taxRatePercent < 0 || taxRatePercent > 100) return 'tax';
    return null;
  }
}
